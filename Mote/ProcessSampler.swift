import Darwin
import Foundation
import IOKit

nonisolated enum UsageSample: Sendable {
    case measuring
    /// `unreadable` counts processes macOS would not describe to this user.
    case ready([AppUsage], unreadable: Int)
    case unavailable
}

/// Reads per-process usage. Only runs while a section of the panel is open.
/// An actor, so samples neither overlap nor touch the main thread.
actor ProcessSampler {
    private var cpuTracker = CounterRateTracker<ProcessKey>()
    private var gpuTracker = CounterRateTracker<GPUClient>()
    private var downloadTracker = CounterRateTracker<ProcessKey>()
    private var uploadTracker = CounterRateTracker<ProcessKey>()
    private var lastNetworkSample: UInt64?
    private var lastNetworkResult: UsageSample = .measuring
    private var paths: [ProcessKey: String] = [:]

    func sample(_ metric: UsageMetric, nettop: NettopStream?, foregroundApps: [Int32: String]) -> UsageSample {
        guard let processes = listProcesses() else { return .unavailable }
        let grouper = AppGrouper(processes: processes, foregroundApps: foregroundApps,
                                 responsiblePID: ResponsibleProcess.pid(for:))
        switch metric {
        case .cpu:
            let (resources, unreadable) = ProcessResources.read(processes)
            // The App Sandbox hides other processes; that is not "no usage".
            guard !resources.isEmpty else { return .unavailable }
            var counters: [ProcessKey: UInt64] = [:]
            for (pid, value) in resources { if let key = processes[pid]?.key { counters[key] = value.cpuNanoseconds } }
            guard let rates = cpuTracker.rates(counters, uptime: ProcessInfo.processInfo.systemUptime) else { return .measuring }
            // Same scale as the headline: 100% is every core busy.
            let cores = Double(max(1, ProcessInfo.processInfo.activeProcessorCount))
            return .ready(grouper.group(byPID(rates) { UsageAmount(amount: $0 / 1e9 / cores * 100) }), unreadable: unreadable)

        case .memory:
            let (resources, unreadable) = ProcessResources.read(processes)
            guard !resources.isEmpty else { return .unavailable }
            return .ready(grouper.group(resources.mapValues { UsageAmount(amount: Double($0.memoryBytes)) }), unreadable: unreadable)

        case .gpu:
            guard let clients = GPUClients.read() else { return .unavailable }
            guard let rates = gpuTracker.rates(clients, uptime: ProcessInfo.processInfo.systemUptime) else { return .measuring }
            var usage: [Int32: UsageAmount] = [:]
            for (client, rate) in rates {
                usage[client.pid, default: UsageAmount(amount: 0)].amount += rate / 1e9 * 100
            }
            return .ready(grouper.group(usage), unreadable: 0)

        case .network:
            guard let nettop else { return .unavailable }
            guard let latest = nettop.latest() else { return nettop.hasFailed ? .unavailable : .measuring }
            guard latest.sequence != lastNetworkSample else {
                return nettop.hasFailed ? .unavailable : lastNetworkResult
            }
            lastNetworkSample = latest.sequence
            var inbound: [ProcessKey: UInt64] = [:], outbound: [ProcessKey: UInt64] = [:]
            for (pid, counters) in latest.counters {
                guard let key = processes[pid]?.key else { continue }
                inbound[key] = counters.inbound
                outbound[key] = counters.outbound
            }
            let down = downloadTracker.rates(inbound, uptime: latest.uptime)
            let up = uploadTracker.rates(outbound, uptime: latest.uptime)
            if let down, let up {
                var usage: [Int32: UsageAmount] = [:]
                for (key, rate) in down { usage[key.pid] = UsageAmount(amount: rate, upload: up[key] ?? 0) }
                for (key, rate) in up where usage[key.pid] == nil { usage[key.pid] = UsageAmount(amount: 0, upload: rate) }
                lastNetworkResult = .ready(grouper.group(usage), unreadable: 0)
            } else {
                lastNetworkResult = .measuring
            }
            return lastNetworkResult
        }
    }

    /// Old baselines would average over the time the section was closed.
    func reset() {
        cpuTracker = CounterRateTracker()
        gpuTracker = CounterRateTracker()
        downloadTracker = CounterRateTracker()
        uploadTracker = CounterRateTracker()
        lastNetworkSample = nil
        lastNetworkResult = .measuring
    }

    private func byPID(_ rates: [ProcessKey: Double], _ convert: (Double) -> UsageAmount) -> [Int32: UsageAmount] {
        Dictionary(rates.map { ($0.key.pid, convert($0.value)) }, uniquingKeysWith: { first, _ in first })
    }

    private func listProcesses() -> [Int32: ProcessEntry]? {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var length = 0
        guard sysctl(&mib, 3, nil, &length, nil, 0) == 0, length > 0 else { return nil }
        let stride = MemoryLayout<kinfo_proc>.stride
        // Room for processes that start between the two calls.
        var buffer = [kinfo_proc](repeating: kinfo_proc(), count: length / stride + 64)
        length = buffer.count * stride
        guard sysctl(&mib, 3, &buffer, &length, nil, 0) == 0 else { return nil }

        var result: [Int32: ProcessEntry] = [:]
        var livePaths: [ProcessKey: String] = [:]
        for info in buffer.prefix(length / stride) {
            let pid = info.kp_proc.p_pid
            let start = info.kp_proc.p_starttime
            let key = ProcessKey(pid: pid, startTime: UInt64(max(0, start.tv_sec)) * 1_000_000 + UInt64(max(0, start.tv_usec)))
            let path = paths[key] ?? Self.path(of: pid)
            livePaths[key] = path
            let command = withUnsafeBytes(of: info.kp_proc.p_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            result[pid] = ProcessEntry(key: key, parent: info.kp_eproc.e_ppid, userID: info.kp_eproc.e_ucred.cr_uid,
                                       command: command, path: path)
        }
        paths = livePaths
        return result
    }

    private static func path(of pid: Int32) -> String? {
        var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(decoding: buffer.prefix(Int(length)), as: UTF8.self)
    }
}

// MARK: - CPU and memory

private nonisolated enum ProcessResources {
    struct Values { let cpuNanoseconds: UInt64; let memoryBytes: UInt64 }

    private static let timebase: Double = {
        var info = mach_timebase_info_data_t()
        guard mach_timebase_info(&info) == KERN_SUCCESS, info.denom > 0 else { return 1 }
        return Double(info.numer) / Double(info.denom)
    }()

    /// libproc describes this user's processes. Others (WindowServer, daemons)
    /// come from Apple's `ps`, which may read them without administrator access.
    static func read(_ processes: [Int32: ProcessEntry]) -> ([Int32: Values], unreadable: Int) {
        var values: [Int32: Values] = [:]
        var missing: [Int32] = []
        for pid in processes.keys {
            var info = rusage_info_v4()
            let result = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
            }
            if result == 0 {
                let ticks = Double(info.ri_user_time) + Double(info.ri_system_time)
                values[pid] = Values(cpuNanoseconds: UInt64(ticks * timebase), memoryBytes: info.ri_phys_footprint)
            } else if errno != ESRCH {
                missing.append(pid)
            }
        }
        guard !missing.isEmpty else { return (values, 0) }
        let rows = PSOutput.parse(run("/bin/ps", ["-axo", "pid=,rss=,time="]) ?? "")
        var unreadable = 0
        for pid in missing {
            if let row = rows[pid] {
                values[pid] = Values(cpuNanoseconds: row.cpuNanoseconds, memoryBytes: row.residentBytes)
            } else if pid == 0 || kill(pid, 0) == 0 || errno == EPERM {
                unreadable += 1
            }
        }
        return (values, unreadable)
    }

    private static func run(_ path: String, _ arguments: [String]) -> String? {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.environment = ["LC_ALL": "C"]
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.standardOutput = pipe
        do { try process.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
    }
}

// MARK: - GPU

/// One connection to the GPU driver. The registry ID is never reused, so a
/// recycled PID cannot inherit a baseline.
nonisolated struct GPUClient: Hashable, Sendable {
    let registryID: UInt64
    let pid: Int32

    /// "pid 419, WindowServer"
    static func pid(fromCreator creator: String) -> Int32? {
        guard creator.hasPrefix("pid ") else { return nil }
        return Int32(creator.dropFirst(4).prefix { $0 != "," })
    }
}

private nonisolated enum GPUClients {
    /// Accumulated GPU nanoseconds by client; nil when the driver has none.
    static func read() -> [GPUClient: UInt64]? {
        var services: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &services) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(services) }
        var result: [GPUClient: UInt64] = [:]
        while case let service = IOIteratorNext(services), service != 0 {
            defer { IOObjectRelease(service) }
            var children: io_iterator_t = 0
            guard IORegistryEntryGetChildIterator(service, kIOServicePlane, &children) == KERN_SUCCESS else { continue }
            defer { IOObjectRelease(children) }
            while case let child = IOIteratorNext(children), child != 0 {
                defer { IOObjectRelease(child) }
                guard let creator = property("IOUserClientCreator", of: child) as? String,
                      let pid = GPUClient.pid(fromCreator: creator),
                      let entries = property("AppUsage", of: child) as? [[String: Any]] else { continue }
                var id: UInt64 = 0
                guard IORegistryEntryGetRegistryEntryID(child, &id) == KERN_SUCCESS else { continue }
                result[GPUClient(registryID: id, pid: pid)] = entries.reduce(UInt64(0)) {
                    $0 &+ (($1["accumulatedGPUTime"] as? NSNumber)?.uint64Value ?? 0)
                }
            }
        }
        return result.isEmpty ? nil : result
    }

    private static func property(_ key: String, of entry: io_registry_entry_t) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }
}

// MARK: - Responsible process

/// The attribution Activity Monitor uses to put helpers under their app. It is
/// not public API, so everything still works without it.
private nonisolated enum ResponsibleProcess {
    private typealias Lookup = @convention(c) (Int32) -> Int32
    private static let lookup: Lookup? = {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid") else { return nil }
        return unsafeBitCast(symbol, to: Lookup.self)
    }()

    static func pid(for pid: Int32) -> Int32? {
        guard let result = lookup?(pid), result > 0 else { return nil }
        return result
    }
}

// MARK: - Network

/// One `nettop` child that lives only while the Network section is open.
nonisolated final class NettopStream: @unchecked Sendable {
    struct Sample: Sendable {
        let sequence: UInt64
        let uptime: TimeInterval
        let counters: [Int32: NettopParser.Counters]
    }

    // nettop buffers its output unless it writes to a terminal, and spins at full
    // CPU when its input is closed, so both ends are a pseudo-terminal. The shell
    // waits on a pipe that only Mote holds: when Mote stops, quits or crashes the
    // pipe closes, `read` returns and nettop is terminated.
    private static let script = """
        /usr/bin/nettop -P -x -n -t external -J bytes_in,bytes_out -s 1 -L 0 0<&1 &
        read -r _
        kill $!
        """

    private let process = Process()
    private let lifeline = Pipe()
    private let terminal: FileHandle
    private let lock = NSLock()
    private let started = ProcessInfo.processInfo.systemUptime
    private var parser = NettopParser()
    private var pending = Data()
    private var headerUptime: TimeInterval = 0
    private var sample: Sample?

    init?() {
        var primary: Int32 = -1, secondary: Int32 = -1
        guard openpty(&primary, &secondary, nil, nil, nil) == 0 else { return nil }
        terminal = FileHandle(fileDescriptor: primary, closeOnDealloc: true)
        let output = FileHandle(fileDescriptor: secondary, closeOnDealloc: true)
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", Self.script]
        process.environment = ["LC_ALL": "C", "TERM": "dumb"]
        process.standardInput = lifeline
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        try? output.close()
        terminal.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil } else { self?.receive(data) }
        }
    }

    deinit { stop() }

    func stop() {
        terminal.readabilityHandler = nil
        try? lifeline.fileHandleForWriting.close()
    }

    func latest() -> Sample? { lock.withLock { sample } }

    /// No complete sample for a while: nettop is missing, blocked or has ended.
    var hasFailed: Bool {
        ProcessInfo.processInfo.systemUptime - (latest()?.uptime ?? started) > 10
    }

    private func receive(_ data: Data) {
        lock.withLock {
            pending.append(data)
            while let newline = pending.firstIndex(of: 0x0A) {
                let line = String(decoding: pending[pending.startIndex..<newline], as: UTF8.self)
                pending.removeSubrange(pending.startIndex...newline)
                let isHeader = line.hasPrefix("time,")
                if let counters = parser.consume(line) {
                    sample = Sample(sequence: (sample?.sequence ?? 0) + 1, uptime: headerUptime, counters: counters)
                }
                if isHeader { headerUptime = ProcessInfo.processInfo.systemUptime }
            }
            if pending.count > 1_000_000 { pending.removeAll() }
        }
    }
}

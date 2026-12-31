import Foundation

// Parsing, rate and grouping logic for "who is using it". No system calls here,
// so every rule can be tested with fixtures.

nonisolated enum UsageMetric: String, CaseIterable, Sendable {
    case gpu, memory, cpu, network
}

/// A PID alone is not an identity: macOS reuses them.
nonisolated struct ProcessKey: Hashable, Sendable {
    let pid: Int32
    let startTime: UInt64
}

nonisolated struct ProcessEntry: Equatable, Sendable {
    let key: ProcessKey
    let parent: Int32
    let userID: UInt32
    let command: String
    let path: String?

    var name: String {
        guard let path, let last = path.split(separator: "/").last else { return command }
        return String(last)
    }
}

/// `upload` is only used by the network metric, where `amount` is download.
nonisolated struct UsageAmount: Equatable, Sendable {
    var amount: Double
    var upload: Double = 0
    var total: Double { amount + upload }

    static func + (lhs: Self, rhs: Self) -> Self {
        Self(amount: lhs.amount + rhs.amount, upload: lhs.upload + rhs.upload)
    }
}

// MARK: - Rates

/// Turns cumulative counters into per-second rates. A key without a baseline is
/// left out rather than reported as zero.
nonisolated struct CounterRateTracker<Key: Hashable & Sendable>: Sendable {
    private var previous: [Key: UInt64] = [:]
    private var previousUptime: TimeInterval?
    private let maximumGap: TimeInterval

    init(maximumGap: TimeInterval = 10) { self.maximumGap = maximumGap }

    /// Nil means "still measuring": there is no usable earlier sample.
    mutating func rates(_ counters: [Key: UInt64], uptime: TimeInterval) -> [Key: Double]? {
        defer { previous = counters; previousUptime = uptime }
        guard let previousUptime else { return nil }
        let elapsed = uptime - previousUptime
        guard elapsed.isFinite, elapsed > 0, elapsed <= maximumGap else { return nil }
        var result: [Key: Double] = [:]
        for (key, value) in counters {
            guard let baseline = previous[key], value >= baseline else { continue }
            result[key] = Double(value - baseline) / elapsed
        }
        return result
    }
}

// MARK: - Command output

nonisolated enum PSOutput {
    struct Row: Equatable, Sendable {
        let residentBytes: UInt64
        let cpuNanoseconds: UInt64
    }

    /// Parses `ps -axo pid=,rss=,time=`. Malformed lines are skipped.
    static func parse(_ text: String) -> [Int32: Row] {
        var rows: [Int32: Row] = [:]
        for line in text.split(separator: "\n") {
            let fields = line.split(separator: " ", omittingEmptySubsequences: true)
            guard fields.count == 3, let pid = Int32(fields[0]), let kilobytes = UInt64(fields[1]),
                  kilobytes < UInt64.max / 1024, let time = nanoseconds(fields[2]) else { continue }
            rows[pid] = Row(residentBytes: kilobytes * 1024, cpuNanoseconds: time)
        }
        return rows
    }

    /// `[hours:]minutes:seconds.hundredths`
    static func nanoseconds(_ text: Substring) -> UInt64? {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard (2...3).contains(parts.count) else { return nil }
        var seconds = 0.0
        for part in parts {
            guard let value = Double(part), value.isFinite, value >= 0 else { return nil }
            seconds = seconds * 60 + value
        }
        guard seconds < 1e9 else { return nil }
        return UInt64((seconds * 1e9).rounded())
    }
}

/// Reads `nettop -P -x -L 0 -J bytes_in,bytes_out`. Every sample starts with a
/// header line, so a sample is complete once the next header arrives.
nonisolated struct NettopParser: Sendable {
    struct Counters: Equatable, Sendable {
        var inbound: UInt64
        var outbound: UInt64
    }

    private var current: [Int32: Counters]?

    mutating func consume(_ line: String) -> [Int32: Counters]? {
        let fields = line.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: ",", omittingEmptySubsequences: false)
        if fields.count >= 4, fields[0] == "time", fields[2] == "bytes_in", fields[3] == "bytes_out" {
            defer { current = [:] }
            return current
        }
        // time,name.pid,in,out, — the name itself may contain commas and dots.
        guard current != nil, fields.count >= 5, fields.last == "",
              let outbound = UInt64(fields[fields.count - 2]),
              let inbound = UInt64(fields[fields.count - 3]) else { return nil }
        let process = fields[1..<(fields.count - 3)].joined(separator: ",")
        guard let dot = process.lastIndex(of: "."),
              let pid = Int32(process[process.index(after: dot)...]), pid >= 0 else { return nil }
        let existing = current?[pid] ?? Counters(inbound: 0, outbound: 0)
        current?[pid] = Counters(inbound: existing.inbound &+ inbound, outbound: existing.outbound &+ outbound)
        return nil
    }
}

// MARK: - Grouping by app

nonisolated struct ProcessUsage: Equatable, Sendable, Identifiable {
    let key: ProcessKey
    let name: String
    let usage: UsageAmount
    var id: ProcessKey { key }
}

nonisolated struct AppUsage: Equatable, Sendable, Identifiable {
    enum Kind: Equatable, Sendable {
        case app(bundlePath: String)
        case system
        case commandLine
    }

    let id: String
    let name: String
    let kind: Kind
    let usage: UsageAmount
    let processes: [ProcessUsage]
}

nonisolated struct AppGrouper {
    let processes: [Int32: ProcessEntry]
    /// Bundle paths of apps with a Dock icon, by PID. These win over the
    /// outermost bundle, so Simulator is not reported as Xcode.
    let foregroundApps: [Int32: String]
    let responsiblePID: (Int32) -> Int32?

    static func outermostApp(in path: String?) -> String? {
        guard let path else { return nil }
        let components = path.split(separator: "/")
        // The executable itself is never the bundle.
        guard let index = components.dropLast().firstIndex(where: { $0.lowercased().hasSuffix(".app") }) else { return nil }
        return "/" + components[...index].joined(separator: "/")
    }

    func bundlePath(for pid: Int32) -> String? {
        if let own = foregroundApps[pid] { return own }
        if let responsible = responsiblePID(pid), responsible > 1, responsible != pid,
           let app = app(of: responsible) { return app }
        if let own = Self.outermostApp(in: processes[pid]?.path) { return own }
        var visited: Set<Int32> = [pid]
        var next = processes[pid]?.parent
        while let parent = next, parent > 1, visited.insert(parent).inserted {
            if let app = app(of: parent) { return app }
            next = processes[parent]?.parent
        }
        return nil
    }

    private func app(of pid: Int32) -> String? {
        foregroundApps[pid] ?? Self.outermostApp(in: processes[pid]?.path)
    }

    func group(_ usage: [Int32: UsageAmount], limit: Int = 5) -> [AppUsage] {
        struct Bucket { var name: String; var kind: AppUsage.Kind; var members: [ProcessUsage] }
        var buckets: [String: Bucket] = [:]
        for (pid, amount) in usage where amount.total > 0 {
            // A process that has already exited can no longer be named.
            guard let process = processes[pid] else { continue }
            let member = ProcessUsage(key: process.key, name: process.name, usage: amount)
            if let bundle = bundlePath(for: pid) {
                let file = String(bundle.split(separator: "/").last ?? "App")
                buckets[bundle, default: Bucket(name: String(file.dropLast(4)), kind: .app(bundlePath: bundle), members: [])]
                    .members.append(member)
            } else {
                let id = process.path ?? process.name
                buckets[id, default: Bucket(name: process.name, kind: Self.isSystem(process) ? .system : .commandLine, members: [])]
                    .members.append(member)
            }
        }
        return buckets.map { id, bucket in
            AppUsage(id: id, name: bucket.name, kind: bucket.kind,
                     usage: bucket.members.reduce(UsageAmount(amount: 0)) { $0 + $1.usage },
                     processes: bucket.members.sorted {
                         ($0.usage.total, $1.key.pid) > ($1.usage.total, $0.key.pid)
                     })
        }
        .sorted { ($0.usage.total, $1.id) > ($1.usage.total, $0.id) }
        .prefix(limit).map { $0 }
    }

    static func isSystem(_ process: ProcessEntry) -> Bool {
        if process.userID < 500 { return true }
        guard let path = process.path else { return false }
        return ["/System/", "/usr/libexec/", "/usr/sbin/", "/sbin/", "/Library/Apple/"].contains { path.hasPrefix($0) }
    }
}

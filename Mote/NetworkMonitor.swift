import Foundation
import Darwin

struct NetworkCounters: Equatable, Sendable {
    let inbound: UInt64
    let outbound: UInt64
}

struct NetworkRates: Equatable, Sendable {
    let inbound: UInt64
    let outbound: UInt64
}

/// A baseline per interface avoids spikes when an interface appears/disappears.
struct NetworkRateTracker {
    private var previous: [UInt16: NetworkCounters] = [:]
    private var previousUptime: TimeInterval?

    mutating func reset() {
        previous = [:]
        previousUptime = nil
    }

    mutating func sample(_ counters: [UInt16: NetworkCounters], uptime: TimeInterval) -> NetworkRates? {
        defer { previous = counters; previousUptime = uptime }
        guard let previousUptime else { return nil }
        let elapsed = uptime - previousUptime
        // Timer stalls and wake transitions establish a fresh baseline.
        guard elapsed.isFinite, elapsed > 0, elapsed <= 5 else { return nil }
        var inbound: Double = 0
        var outbound: Double = 0
        for (index, current) in counters {
            guard let baseline = previous[index] else { continue }
            if current.inbound >= baseline.inbound { inbound += Double(current.inbound - baseline.inbound) }
            if current.outbound >= baseline.outbound { outbound += Double(current.outbound - baseline.outbound) }
        }
        return NetworkRates(inbound: Self.rate(inbound / elapsed), outbound: Self.rate(outbound / elapsed))
    }

    private static func rate(_ value: Double) -> UInt64 {
        // Keep all byte rates safe for ByteCountFormatter's signed input.
        guard value.isFinite, value >= 0 else { return 0 }
        if value >= Double(Int64.max) { return UInt64(Int64.max) }
        return UInt64(value)
    }
}

struct NetworkMonitor {
    /// Ethernet-type en* interfaces only. Tunnel/bridge/AWDL totals would
    /// otherwise duplicate the same traffic. Counters are native 64-bit.
    func sample() -> [UInt16: NetworkCounters]? {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var length = 0
        guard sysctl(&mib, UInt32(mib.count), nil, &length, nil, 0) == 0 else { return nil }
        guard length > 0 else { return [:] }
        var buffer = [UInt8](repeating: 0, count: length)
        let result = buffer.withUnsafeMutableBytes { bytes in
            sysctl(&mib, UInt32(mib.count), bytes.baseAddress, &length, nil, 0)
        }
        guard result == 0, length <= buffer.count else { return nil }
        return buffer.withUnsafeBytes { bytes in
            var counters: [UInt16: NetworkCounters] = [:]
            var offset = 0
            while offset + 4 <= length {
                let messageLength = Int(bytes.loadUnaligned(fromByteOffset: offset, as: UInt16.self))
                guard messageLength >= 4, messageLength <= length - offset else { return nil }
                if bytes[offset + 3] == UInt8(RTM_IFINFO2) {
                    guard messageLength >= MemoryLayout<if_msghdr2>.size else { return nil }
                    let header = bytes.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                    var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                    guard if_indextoname(UInt32(header.ifm_index), &name) != nil else {
                        offset += messageLength
                        continue
                    }
                    let interfaceName = String(decoding: name.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
                    if header.ifm_flags & IFF_UP != 0,
                       header.ifm_flags & IFF_LOOPBACK == 0,
                       interfaceName.hasPrefix("en"),
                       header.ifm_data.ifi_type == UInt8(IFT_ETHER) {
                        counters[header.ifm_index] = NetworkCounters(
                            inbound: header.ifm_data.ifi_ibytes,
                            outbound: header.ifm_data.ifi_obytes
                        )
                    }
                }
                offset += messageLength
            }
            return counters
        }
    }
}

import Foundation
import IOKit
import Metal
import CoreFoundation

struct GPUSnapshot: Equatable, Sendable {
    let deviceName: String
    let utilization: Double
    let rendererUtilization: Double?
    let tilerUtilization: Double?
    let memoryInUse: UInt64?
    let memoryAllocated: UInt64?
    let timestamp: Date
}

struct GPUAvailabilityTracker {
    private var lastValid: GPUSnapshot?
    private(set) var failureCount = 0

    mutating func consume(_ snapshot: GPUSnapshot?) -> GPUSnapshot? {
        if let snapshot {
            failureCount = 0
            lastValid = snapshot
            return snapshot
        }
        failureCount = min(failureCount + 1, 3)
        return failureCount < 3 ? lastValid : nil
    }
}

struct GPUMonitor {
    func sample() -> GPUSnapshot? {
        guard let matchingDictionary = IOServiceMatching("IOAccelerator") else { return nil }

        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(
            kIOMainPortDefault,
            matchingDictionary,
            &iterator
        ) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }

        let devices = MTLCopyAllDevices()
        var bestSnapshot: GPUSnapshot?
        var service = IOIteratorNext(iterator)

        while service != 0 {
            let deviceName = name(for: service, devices: devices)
            if let snapshot = Self.snapshot(from: registryDictionary(service: service), deviceName: deviceName) {
                if bestSnapshot == nil || snapshot.utilization > bestSnapshot?.utilization ?? 0 {
                    bestSnapshot = snapshot
                }
            }

            IOObjectRelease(service)
            service = IOIteratorNext(iterator)
        }

        return bestSnapshot
    }

    /// Converts one IORegistry PerformanceStatistics dictionary into a sample.
    /// Kept separate from IOKit iteration so its input validation is testable.
    nonisolated static func snapshot(from statistics: NSDictionary?, deviceName: String, timestamp: Date = Date()) -> GPUSnapshot? {
        guard let statistics else { return nil }

        let utilization = number(in: statistics, keys: ["Device Utilization %"])
        guard let utilizationValue = utilization, isValidUtilization(utilizationValue) else { return nil }

        let rendererUtilization = number(in: statistics, keys: ["Renderer Utilization %"])
            .flatMap { isValidUtilization($0) ? $0 : nil }
        let tilerUtilization = number(in: statistics, keys: ["Tiler Utilization %"])
            .flatMap { isValidUtilization($0) ? $0 : nil }

        let memoryInUse = unsignedInteger(in: statistics, keys: [
            "In use system memory",
            "In use system memory (driver)",
            "vramUsedBytes",
        ])

        let memoryAllocated = unsignedInteger(in: statistics, keys: [
            "Alloc system memory",
            "gartUsedBytes",
        ])

        return GPUSnapshot(
            deviceName: deviceName,
            utilization: utilizationValue,
            rendererUtilization: rendererUtilization,
            tilerUtilization: tilerUtilization,
            memoryInUse: memoryInUse,
            memoryAllocated: memoryAllocated,
            timestamp: timestamp
        )
    }

    private func name(for service: io_registry_entry_t, devices: [MTLDevice]) -> String {
        // Metal's registryID identifies a GPU registry entry. Walk only this
        // accelerator's ancestors, rather than label every sample as default.
        var entry = service
        IOObjectRetain(entry)
        defer { IOObjectRelease(entry) }
        while entry != 0 {
            var identifier: UInt64 = 0
            if IORegistryEntryGetRegistryEntryID(entry, &identifier) == KERN_SUCCESS,
               let device = devices.first(where: { $0.registryID == identifier }) {
                return device.name
            }
            var parent: io_registry_entry_t = 0
            guard IORegistryEntryGetParentEntry(entry, kIOServicePlane, &parent) == KERN_SUCCESS else { break }
            IOObjectRelease(entry)
            entry = parent
        }
        // The only available Metal GPU is an unambiguous fallback. With
        // multiple devices, an unknown name is safer than a wrong one.
        return devices.count == 1 ? devices[0].name : "GPU (unidentified)"
    }

    private func registryDictionary(service: io_registry_entry_t) -> NSDictionary? {
        IORegistryEntryCreateCFProperty(
            service,
            "PerformanceStatistics" as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() as? NSDictionary
    }

    nonisolated private static func number(in dictionary: NSDictionary, keys: [String]) -> Double? {
        for key in keys {
            if let value = dictionary[key] as? NSNumber,
               CFGetTypeID(value) != CFBooleanGetTypeID() {
                return value.doubleValue
            }
        }
        return nil
    }

    nonisolated private static func unsignedInteger(in dictionary: NSDictionary, keys: [String]) -> UInt64? {
        for key in keys {
            if let value = dictionary[key] as? NSNumber,
               CFGetTypeID(value) != CFBooleanGetTypeID() {
                let decimal = value.decimalValue
                guard !decimal.isNaN, decimal >= 0,
                      decimal <= Decimal(Int64.max) else { continue }
                let integer = value.uint64Value
                guard Decimal(integer) == decimal else { continue }
                return integer
            }
        }
        return nil
    }

    nonisolated private static func isValidUtilization(_ value: Double) -> Bool {
        !value.isNaN && !value.isInfinite && (0...100).contains(value)
    }

}

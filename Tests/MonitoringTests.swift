import Foundation
import Testing
@testable import MoteCore

@Test func appleSiliconSnapshot() throws {
    let timestamp = Date(timeIntervalSince1970: 123)
    let snapshot = try #require(GPUMonitor.snapshot(from: [
        "Device Utilization %": 22, "Renderer Utilization %": 21,
        "Tiler Utilization %": 14, "In use system memory": 1_036_320_768,
        "Alloc system memory": 2_000_000_000
    ], deviceName: "Fixture GPU", timestamp: timestamp))
    #expect(snapshot.deviceName == "Fixture GPU")
    #expect(snapshot.utilization == 22)
    #expect(snapshot.rendererUtilization == 21)
    #expect(snapshot.tilerUtilization == 14)
    #expect(snapshot.memoryInUse == 1_036_320_768)
    #expect(snapshot.memoryAllocated == 2_000_000_000)
    #expect(snapshot.timestamp == timestamp)
}

@Test(arguments: ["Renderer Utilization %", "Tiler Utilization %", "In use system memory", "Alloc system memory"])
func missingOptionalField(key: String) throws {
    var fields: [String: Any] = ["Device Utilization %": 25, "Renderer Utilization %": 10,
                               "Tiler Utilization %": 12, "In use system memory": 100,
                               "Alloc system memory": 200]
    fields.removeValue(forKey: key)
    let snapshot = try #require(GPUMonitor.snapshot(from: fields as NSDictionary, deviceName: "GPU"))
    #expect(snapshot.utilization == 25)
    switch key {
    case "Renderer Utilization %": #expect(snapshot.rendererUtilization == nil)
    case "Tiler Utilization %": #expect(snapshot.tilerUtilization == nil)
    case "In use system memory": #expect(snapshot.memoryInUse == nil)
    default: #expect(snapshot.memoryAllocated == nil)
    }
}

@Test(arguments: [-1.0, 100.1, 200.0, Double.infinity, Double.nan])
func invalidUtilization(value: Double) {
    #expect(GPUMonitor.snapshot(from: ["Device Utilization %": value], deviceName: "GPU") == nil)
}

@Test func badFieldTypesAndEmptyInput() throws {
    #expect(GPUMonitor.snapshot(from: [:], deviceName: "GPU") == nil)
    #expect(GPUMonitor.snapshot(from: nil, deviceName: "GPU") == nil)
    #expect(GPUMonitor.snapshot(from: ["Device Utilization %": "22"], deviceName: "GPU") == nil)
    #expect(GPUMonitor.snapshot(from: ["Device Utilization %": true], deviceName: "GPU") == nil)
    #expect(GPUMonitor.snapshot(from: ["GPU Core Utilization": 22], deviceName: "GPU") == nil)
    let snapshot = try #require(GPUMonitor.snapshot(from: ["Device Utilization %": 0,
        "Renderer Utilization %": -1, "Tiler Utilization %": "bad"], deviceName: "GPU"))
    #expect(snapshot.rendererUtilization == nil)
    #expect(snapshot.tilerUtilization == nil)
}

@Test func unsafeMemoryIsRejected() throws {
    for value: Any in [NSNumber(value: -1), NSNumber(value: true), NSNumber(value: 1.5),
                       NSNumber(value: UInt64.max), NSNumber(value: Double.infinity), "123"] {
        let snapshot = try #require(GPUMonitor.snapshot(from: ["Device Utilization %": 100,
            "In use system memory": value], deviceName: "GPU"))
        #expect(snapshot.memoryInUse == nil)
    }
}

@Test func networkElapsedAnd64BitCounters() throws {
    var tracker = NetworkRateTracker()
    let start: UInt64 = 10_000_000_000
    #expect(tracker.sample([1: .init(inbound: start, outbound: start)], uptime: 10) == nil)
    let result = tracker.sample([1: .init(inbound: start + 4_000, outbound: start + 1_000)], uptime: 12)
    let rates = try #require(result)
    #expect(rates == NetworkRates(inbound: 2_000, outbound: 500))
}

@Test func networkInterfaceChangesAndReset() throws {
    var tracker = NetworkRateTracker()
    _ = tracker.sample([1: .init(inbound: 100, outbound: 100)], uptime: 1)
    let addedResult = tracker.sample([1: .init(inbound: 200, outbound: 300),
        2: .init(inbound: 9_000_000, outbound: 9_000_000)], uptime: 2)
    let added = try #require(addedResult)
    #expect(added == NetworkRates(inbound: 100, outbound: 200))
    let removedResult = tracker.sample([1: .init(inbound: 250, outbound: 350)], uptime: 3)
    let removed = try #require(removedResult)
    #expect(removed == NetworkRates(inbound: 50, outbound: 50))
    let resetResult = tracker.sample([1: .init(inbound: 0, outbound: 0)], uptime: 4)
    let reset = try #require(resetResult)
    #expect(reset == NetworkRates(inbound: 0, outbound: 0))
    tracker.reset()
    #expect(tracker.sample([1: .init(inbound: 1000, outbound: 1000)], uptime: 5) == nil)
}

@Test func networkStallsAndInvalidTime() {
    var tracker = NetworkRateTracker()
    _ = tracker.sample([1: .init(inbound: 0, outbound: 0)], uptime: 1)
    #expect(tracker.sample([1: .init(inbound: 100, outbound: 100)], uptime: 100) == nil)
    #expect(tracker.sample([1: .init(inbound: 200, outbound: 200)], uptime: 100) == nil)
}

@Test func gpuFailureRetentionAndRecovery() throws {
    var state = GPUAvailabilityTracker()
    let initial = state.consume(nil)
    #expect(initial == nil)
    let snapshot = try #require(GPUMonitor.snapshot(from: ["Device Utilization %": 25], deviceName: "GPU"))
    let success = state.consume(snapshot)
    #expect(success == snapshot)
    #expect(state.failureCount == 0)
    let first = state.consume(nil)
    let second = state.consume(nil)
    let third = state.consume(nil)
    #expect(first == snapshot)
    #expect(second == snapshot)
    #expect(third == nil)
    for _ in 0..<100 { _ = state.consume(nil) }
    #expect(state.failureCount == 3)
    let recovered = state.consume(snapshot)
    #expect(recovered == snapshot)
    #expect(state.failureCount == 0)
}

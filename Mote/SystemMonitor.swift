import Combine
import Foundation
import SwiftUI
import Darwin
import AppKit

@MainActor
class SystemMonitor: ObservableObject {
    @Published var cpuUsage: Double?
    @Published var gpuUsage: Double?
    @Published private(set) var gpuInfo: GPUInfo?
    @Published var memoryInfo = MemoryInfo(total: 0, used: 0)
    @Published var networkStats: NetworkInfo = NetworkInfo()
    @Published private(set) var downloadHistory = [UInt64?]()
    @Published private(set) var uploadHistory = [UInt64?]()
    @Published private(set) var gpuHistory = [GPUHistorySample]()
    @Published private(set) var cpuHistory = [Double?]()
    @Published private(set) var memoryHistory = [Double?]()

    private let gpuMonitor = GPUMonitor()
    private let networkMonitor = NetworkMonitor()
    private var networkTracker = NetworkRateTracker()
    private var workspaceNotifications = Set<AnyCancellable>()
    private var timer: Timer?
    private let updateInterval: TimeInterval = 1.0

    private var gpuAvailability = GPUAvailabilityTracker()

    private func createGPUInfo(from snapshot: GPUSnapshot) -> GPUInfo {
        GPUInfo(
            name: snapshot.deviceName,
            utilization: snapshot.utilization,
            rendererUtilization: snapshot.rendererUtilization,
            tilerUtilization: snapshot.tilerUtilization,
            memoryInUse: snapshot.memoryInUse,
            memoryAllocated: snapshot.memoryAllocated
        )
    }
    
    private func updateGPUState() {
        let snapshot = gpuMonitor.sample()

        if let validSnapshot = gpuAvailability.consume(snapshot) {
            gpuInfo = createGPUInfo(from: validSnapshot)
            gpuUsage = validSnapshot.utilization
        } else {
            gpuInfo = nil
            gpuUsage = nil
        }

        // A failed reading is intentionally represented as nil rather than a
        // fabricated zero, even while the headline retains its last value.
        gpuHistory.append(GPUHistorySample(
            timestamp: Date(),
            utilization: snapshot?.utilization,
            rendererUtilization: snapshot?.rendererUtilization,
            tilerUtilization: snapshot?.tilerUtilization
        ))
        if gpuHistory.count > 60 {
            gpuHistory.removeFirst(gpuHistory.count - 60)
        }
    }

    struct MemoryInfo {
        let total: UInt64
        var used: UInt64
        var usagePercentage: Double {
            guard total > 0 else { return 0.0 }
            return (Double(used) / Double(total)) * 100
        }
    }
    
    struct NetworkInfo {
        var bytesIn: UInt64 = 0
        var bytesOut: UInt64 = 0
        var bytesInPerSecond: UInt64 = 0
        var bytesOutPerSecond: UInt64 = 0
        var isAvailable = false
    }

    struct GPUInfo {
        let name: String
        let utilization: Double
        let rendererUtilization: Double?
        let tilerUtilization: Double?
        let memoryInUse: UInt64?
        let memoryAllocated: UInt64?
    }

    struct GPUHistorySample: Equatable {
        let timestamp: Date
        let utilization: Double?
        let rendererUtilization: Double?
        let tilerUtilization: Double?
    }

    private var previousCPUTicks: [UInt32]?
    
    init() {
        updateSystemInfo()
        startMonitoring()
        let notifications = NSWorkspace.shared.notificationCenter
        notifications.publisher(for: NSWorkspace.willSleepNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.stopMonitoring() }
            }.store(in: &workspaceNotifications)
        notifications.publisher(for: NSWorkspace.didWakeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.previousCPUTicks = nil
                    self.networkTracker.reset()
                    self.downloadHistory = []
                    self.uploadHistory = []
                    self.gpuHistory = []
                    self.cpuHistory = []
                    self.memoryHistory = []
                    self.gpuAvailability = GPUAvailabilityTracker()
                    self.updateSystemInfo()
                    self.startMonitoring()
                }
            }.store(in: &workspaceNotifications)
    }
    
    func startMonitoring() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: updateInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.updateSystemInfo()
            }
        }
    }

    func stopMonitoring() {
        timer?.invalidate()
        timer = nil
    }
    
    private func updateSystemInfo() {
        cpuUsage = getCPUUsage()
        memoryInfo = getMemoryInfo()
        networkStats = getNetworkStats()
        updateGPUState()
        appendNetworkHistory()
        cpuHistory = Array((cpuHistory + [cpuUsage]).suffix(60))
        memoryHistory = Array((memoryHistory + [memoryInfo.total > 0 ? memoryInfo.usagePercentage : nil]).suffix(60))
    }
    
    private func getCPUUsage() -> Double? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(
            MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride
        )

        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { reboundPointer in
                host_statistics(host, HOST_CPU_LOAD_INFO, reboundPointer, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        
        let ticks = [
            info.cpu_ticks.0,
            info.cpu_ticks.1,
            info.cpu_ticks.2,
            info.cpu_ticks.3,
        ]
        defer { previousCPUTicks = ticks }
        guard let previousCPUTicks else { return nil }

        let totalDelta = zip(ticks, previousCPUTicks).reduce(UInt64(0)) { partial, pair in
            partial + UInt64(pair.0 &- pair.1)
        }
        let idleIndex = Int(CPU_STATE_IDLE)
        let idleDelta = UInt64(ticks[idleIndex] &- previousCPUTicks[idleIndex])
        guard totalDelta > 0 else { return cpuUsage }
        let usage = 100.0 * Double(totalDelta - idleDelta) / Double(totalDelta)
        return min(max(usage, 0.0), 100.0)
    }
    
    private func getMemoryInfo() -> MemoryInfo {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride
        )

        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { reboundPointer in
                host_statistics64(host, HOST_VM_INFO64, reboundPointer, &count)
            }
        }
        guard result == KERN_SUCCESS else { return MemoryInfo(total: 0, used: 0) }
        
        let pageSize = UInt64(vm_page_size())
        let usedPages = UInt64(stats.wire_count) + UInt64(stats.active_count) + UInt64(stats.compressor_page_count)

        return MemoryInfo(
            total: ProcessInfo.processInfo.physicalMemory,
            used: usedPages * pageSize
        )
    }
    
    private func getNetworkStats() -> NetworkInfo {
        guard let counters = networkMonitor.sample() else {
            networkTracker.reset()
            return NetworkInfo()
        }
        guard let rates = networkTracker.sample(counters, uptime: ProcessInfo.processInfo.systemUptime) else {
            return NetworkInfo()
        }
        return NetworkInfo(bytesInPerSecond: rates.inbound,
                           bytesOutPerSecond: rates.outbound, isAvailable: true)
    }

    private func appendNetworkHistory() {
        downloadHistory.append(networkStats.isAvailable ? networkStats.bytesInPerSecond : nil)
        uploadHistory.append(networkStats.isAvailable ? networkStats.bytesOutPerSecond : nil)
        downloadHistory.removeFirst(max(0, downloadHistory.count - 60))
        uploadHistory.removeFirst(max(0, uploadHistory.count - 60))
    }

}

private func vm_page_size() -> UInt64 {
    UInt64(vm_kernel_page_size)
}

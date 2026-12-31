// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MoteCore",
    platforms: [.macOS(.v14)],
    products: [.library(name: "MoteCore", targets: ["MoteCore"])],
    targets: [
        .target(name: "MoteCore", path: "Mote",
                exclude: ["B-Gauge.icon", "ActivityDashboardView.swift", "MenuBarStatusView.swift", "MyApp.swift",
                          "StatusItemController.swift", "SystemMonitor.swift", "LoginItem.swift", "ProcessActivity.swift", "MenuBarApp", "Assets.xcassets"],
                sources: ["GPUMonitor.swift", "NetworkMonitor.swift", "ProcessUsage.swift", "ProcessSampler.swift"]),
        .testTarget(name: "MoteCoreTests", dependencies: ["MoteCore"], path: "Tests")
    ]
)

import AppKit
import Combine
import SwiftUI

/// AppKit owns the status-item width, avoiding MenuBarExtra's incorrect
/// intrinsic-size measurement for a composite SwiftUI label on current macOS.
@MainActor
final class StatusItemController: NSObject, NSPopoverDelegate {
    private let monitor: SystemMonitor
    private let statusItem: NSStatusItem
    private let popover = NSPopover()
    private let activity = ProcessActivity()
    private var monitorChanges: AnyCancellable?

    init(monitor: SystemMonitor) {
        self.monitor = monitor
        statusItem = NSStatusBar.system.statusItem(withLength: 101)
        super.init()

        guard let button = statusItem.button else { return }
        button.frame.size = NSSize(width: 101, height: 22)
        button.target = self
        button.action = #selector(togglePopover(_:))
        let label = PassthroughView(frame: button.bounds)
        label.autoresizingMask = [.width, .height]
        button.addSubview(label)
        let content = NSHostingView(rootView: MenuBarStatusView(monitor: monitor))
        content.translatesAutoresizingMaskIntoConstraints = false
        label.addSubview(content)
        // The status bar sizes the button from its contents, so the label's size has to reach it.
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: label.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: label.trailingAnchor),
            content.topAnchor.constraint(equalTo: label.topAnchor),
            content.bottomAnchor.constraint(equalTo: label.bottomAnchor),
        ])

        popover.behavior = .transient
        popover.delegate = self
        let dashboard = NSHostingController(
            rootView: ActivityDashboardView().environmentObject(monitor).environmentObject(activity)
        )
        // The panel grows when a section opens; the popover has to follow.
        dashboard.sizingOptions = .preferredContentSize
        popover.contentViewController = dashboard
        updateAccessibilityLabel()
        monitorChanges = monitor.objectWillChange.sink { [weak self] _ in
            Task { @MainActor in self?.updateAccessibilityLabel() }
        }
    }

    @objc private func togglePopover(_ sender: Any?) {
        guard let button = statusItem.button else { return }
        if popover.isShown { popover.performClose(sender) }
        else {
            // A Dock-less app is inactive when its status item is clicked. Without
            // focus the popover draws greyed-out controls and ignores the keyboard.
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    func popoverWillShow(_ notification: Notification) { activity.isPanelOpen = true }
    func popoverDidClose(_ notification: Notification) { activity.isPanelOpen = false }

    private func updateAccessibilityLabel() {
        let gpu = monitor.gpuUsage.map { "\(Int($0.rounded())) percent" } ?? "unavailable"
        let down = Self.rateFormatter.string(fromByteCount: Int64(monitor.networkStats.bytesInPerSecond))
        let up = Self.rateFormatter.string(fromByteCount: Int64(monitor.networkStats.bytesOutPerSecond))
        statusItem.button?.setAccessibilityLabel(
            "CPU \(monitor.cpuUsage.map { "\(Int($0.rounded())) percent" } ?? "unavailable"), memory \(monitor.memoryInfo.total > 0 ? "\(Int(monitor.memoryInfo.usagePercentage.rounded())) percent" : "unavailable"), GPU \(gpu), \(monitor.networkStats.isAvailable ? "download \(down) per second, upload \(up) per second" : "network unavailable")"
        )
    }

    private static let rateFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.countStyle = .file
        return formatter
    }()
}

/// Keeps the whole visual label inside the NSStatusBarButton's click target.
/// A plain container, because Swift 6.3 (Xcode 26.6) crashes when it optimizes
/// the deinit of a generic NSHostingView subclass.
private final class PassthroughView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

import SwiftUI
import AppKit

/// Renders the real dashboard with live local samples, without screen capture.
/// `dashboard-*.png` is the closed panel; `<metric>-*.png` has that section open.
@main
struct CapturePreview {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        let output = CommandLine.arguments.dropFirst().first ?? "docs/images"
        // Optional: `--all` also renders every expanded section.
        let all = CommandLine.arguments.contains("--all")
        try FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
        let monitor = SystemMonitor()
        let activity = ProcessActivity()
        activity.isPanelOpen = true
        RunLoop.main.run(until: Date().addingTimeInterval(all ? 12 : 3))
        try render("dashboard", monitor, activity, to: output)
        guard all else { return }
        for metric in UsageMetric.allCases {
            activity.toggle(metric)
            RunLoop.main.run(until: Date().addingTimeInterval(6))
            if case .ready(let apps, _) = activity.state, let app = apps.max(by: { $0.processes.count < $1.processes.count }) {
                activity.toggleApp(app.id)
            }
            try render(metric.rawValue, monitor, activity, to: output)
        }
        activity.isPanelOpen = false
    }

    @MainActor private static func render(_ file: String, _ monitor: SystemMonitor, _ activity: ProcessActivity, to output: String) throws {
        for (name, scheme) in [("light", ColorScheme.light), ("dark", ColorScheme.dark)] {
            let content = VStack(spacing: 0) {
                HStack {
                    Text("Mote · menu bar")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    MenuBarStatusView(monitor: monitor)
                }
                .padding(.horizontal, 20)
                .frame(height: 40)
                Divider()
                DashboardContent().environmentObject(monitor).environmentObject(activity)
            }
            .frame(width: 380)
            .background(scheme == .dark ? Color(red: 0.082, green: 0.094, blue: 0.11) : Color(red: 0.973, green: 0.976, blue: 0.98))
            .environment(\.colorScheme, scheme)
            let hosting = NSHostingView(rootView: content)
            let size = hosting.fittingSize
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            window.contentView = hosting
            hosting.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            // Always 2x, whatever display happens to be attached.
            guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                                                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else {
                throw NSError(domain: "MotePreview", code: 1)
            }
            bitmap.size = size
            hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
            guard let png = bitmap.representation(using: .png, properties: [:]) else {
                throw NSError(domain: "MotePreview", code: 2)
            }
            try png.write(to: URL(fileURLWithPath: output).appendingPathComponent("\(file)-\(name).png"))
            window.close()
        }
    }
}

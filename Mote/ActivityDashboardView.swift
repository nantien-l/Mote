import SwiftUI

struct ActivityDashboardView: View {
    @State private var contentHeight: CGFloat = 0

    var body: some View {
        ScrollView {
            DashboardContent()
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: 380, height: min(max(contentHeight, 100), Self.maximumHeight))
        .background(PanelBackground())
    }

    /// Leaves room for the popover's arrow and edge below the menu bar.
    private static var maximumHeight: CGFloat {
        max(320, (NSScreen.main?.visibleFrame.height ?? 800) - 24)
    }
}

/// The popover already supplies the glass (a system material before macOS 26), so
/// this only adds a thin tint that keeps text readable over any desktop.
private struct PanelBackground: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Theme.background.opacity(reduceTransparency || contrast == .increased ? 1 : tint)
    }

    /// Dark glass turns mid-gray over a bright window, where light text needs more help.
    private var tint: Double { colorScheme == .dark ? 0.45 : 0.3 }
}

private enum Theme {
    /// Stronger than the system's secondary color, which fades on glass.
    static let secondary = Color.primary.opacity(0.85)
    static let accent = dynamic(light: 0x1C4F67, dark: 0xA9DAEC)
    static let latest = dynamic(light: 0x0E3548, dark: 0xE4F6FD)
    static let upload = dynamic(light: 0x6E3D05, dark: 0xF2C08D)
    static let background = dynamic(light: 0xF8F9FA, dark: 0x15181C)

    private static func dynamic(light: Int, dark: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
    }
}

private enum Format {
    static func percent(_ value: Double) -> String { "\(Int(value.rounded()))%" }

    /// Small shares would all read "0%" without a decimal.
    static func share(_ value: Double) -> String {
        value < 0.05 ? "<0.1%" : value < 10 ? String(format: "%.1f%%", value) : percent(value)
    }

    static func memory(_ bytes: UInt64) -> String { memoryFormatter.string(fromByteCount: Int64(clamping: bytes)) }
    static func rate(_ bytes: UInt64) -> String { rateFormatter.string(fromByteCount: Int64(clamping: bytes)) + "/s" }

    /// One app often moves less than a kilobyte, which would read "0 KB/s".
    static func appRate(_ bytes: Double) -> String {
        bytes < 0.5 ? "0" : bytes < 1_000 ? "<1 KB/s" : rate(UInt64(bytes))
    }

    private static let memoryFormatter = formatter(.memory, [.useMB, .useGB])
    private static let rateFormatter = formatter(.file, [.useKB, .useMB, .useGB])

    private static func formatter(_ style: ByteCountFormatter.CountStyle, _ units: ByteCountFormatter.Units) -> ByteCountFormatter {
        let formatter = ByteCountFormatter()
        formatter.countStyle = style
        formatter.allowedUnits = units
        formatter.allowsNonnumericFormatting = false
        return formatter
    }
}

// MARK: - Dashboard

/// Shared by the popover and offscreen preview rendering.
struct DashboardContent: View {
    @EnvironmentObject private var monitor: SystemMonitor

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            gpu
            Divider()
            memory
            Divider()
            MetricSection(metric: .cpu, title: "CPU", detail: "\(ProcessInfo.processInfo.activeProcessorCount) cores",
                          summary: Self.summary(monitor.cpuUsage)) {
                PercentReadout(value: monitor.cpuUsage, history: monitor.cpuHistory)
            }
            Divider()
            network
        }
        .padding(20)
        .frame(width: 380)
    }

    private var header: some View {
        HStack(spacing: 8) {
            ReactorMark()
                .frame(width: 18, height: 18)
                .accessibilityHidden(true)
            Text("Mote")
                .font(.system(size: 16, weight: .semibold))
            Spacer()
            Menu {
                Toggle("Open at Login", isOn: Binding(
                    get: { LoginItem.isEnabled },
                    set: { LoginItem.setEnabledByUser($0) }
                ))
                Divider()
                Button("About Mote") {
                    NSApp.activate(ignoringOtherApps: true)
                    NSApp.orderFrontStandardAboutPanel(nil)
                }
                Divider()
                Button("Quit Mote") { NSApp.terminate(nil) }
                    .keyboardShortcut("q")
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Mote actions")
        }
    }

    private var gpu: some View {
        MetricSection(metric: .gpu, title: "GPU", detail: monitor.gpuInfo?.name, summary: Self.summary(monitor.gpuUsage)) {
            VStack(alignment: .leading, spacing: 10) {
                PercentReadout(value: monitor.gpuUsage, history: monitor.gpuHistory.map(\.utilization))
                HStack(alignment: .top, spacing: 0) {
                    figure("Renderer", monitor.gpuInfo?.rendererUtilization.map { Format.percent($0) })
                    figure("Tiler", monitor.gpuInfo?.tilerUtilization.map { Format.percent($0) })
                    figure("In use", monitor.gpuInfo?.memoryInUse.map { Format.memory($0) })
                    figure("Allocated", monitor.gpuInfo?.memoryAllocated.map { Format.memory($0) })
                }
            }
        }
    }

    private var memory: some View {
        let info = monitor.memoryInfo
        let value = info.total > 0 ? info.usagePercentage : nil
        return MetricSection(metric: .memory, title: "Memory",
                             detail: info.total > 0 ? "\(Format.memory(info.used)) / \(Format.memory(info.total))" : nil,
                             summary: Self.summary(value)) {
            PercentReadout(value: value, history: monitor.memoryHistory)
        }
    }

    private var network: some View {
        let stats = monitor.networkStats
        let down = stats.isAvailable ? stats.bytesInPerSecond : nil
        let up = stats.isAvailable ? stats.bytesOutPerSecond : nil
        let ceiling = Self.networkCeiling(monitor.downloadHistory + monitor.uploadHistory)
        return MetricSection(metric: .network, title: "Network", detail: "Scale \(Format.rate(UInt64(ceiling)))",
                             summary: "Download \(down.map { Format.rate($0) } ?? "unavailable"), upload \(up.map { Format.rate($0) } ?? "unavailable")") {
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 8) {
                    rate("Download", down, Theme.accent)
                    rate("Upload", up, Theme.upload)
                }
                Spacer(minLength: 0)
                VStack(spacing: 3) {
                    InstrumentChart(lines: [
                        .init(values: monitor.downloadHistory.map { $0.map { Double($0) / ceiling } }, color: Theme.accent),
                        .init(values: monitor.uploadHistory.map { $0.map { Double($0) / ceiling } }, color: Theme.upload, isDashed: true)
                    ])
                    HStack {
                        Text("60s ago")
                        Spacer()
                        Text("Now")
                    }
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.secondary)
                }
                .frame(width: InstrumentChart.width)
            }
        }
    }

    private func figure(_ title: LocalizedStringKey, _ value: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 10)).foregroundStyle(Theme.secondary)
            Text(value ?? "—").font(.system(size: 12).monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func rate(_ title: LocalizedStringKey, _ value: UInt64?, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.system(size: 10)).foregroundStyle(color)
            Text(value.map { Format.rate($0) } ?? "—").font(.system(size: 15).monospacedDigit())
        }
    }

    private static func summary(_ value: Double?) -> String { value.map { Format.percent($0) } ?? "unavailable" }

    /// The next 1, 2 or 5 above the peak, so the scale does not jitter.
    private static func networkCeiling(_ samples: [UInt64?]) -> Double {
        let target = max(1_000, Double(samples.compactMap { $0 }.max() ?? 0) * 1.1)
        let magnitude = pow(10, floor(log10(target)))
        let fraction = target / magnitude
        return (fraction <= 1 ? 1 : fraction <= 2 ? 2 : fraction <= 5 ? 5 : 10) * magnitude
    }
}

// MARK: - Sections

/// The whole reading is one button that opens the list of apps below it.
private struct MetricSection<Reading: View>: View {
    @EnvironmentObject private var activity: ProcessActivity
    let metric: UsageMetric
    let title: LocalizedStringKey
    let detail: String?
    let summary: String
    @ViewBuilder let reading: Reading

    private var isExpanded: Bool { activity.expandedMetric == metric }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { activity.toggle(metric) } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text(title).font(.system(size: 13, weight: .semibold))
                        Spacer()
                        if let detail {
                            Text(detail)
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundStyle(Theme.secondary)
                                .lineLimit(1)
                        }
                        Chevron(isOpen: isExpanded)
                    }
                    reading
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(Text(title))
            .accessibilityValue("\(summary), \(isExpanded ? "expanded" : "collapsed")")
            .accessibilityHint("Shows which apps are using it")
            .accessibilityAction { activity.toggle(metric) }

            if isExpanded { UsageList(metric: metric) }
        }
    }
}

private struct Chevron: View {
    let isOpen: Bool

    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 8, weight: .semibold))
            .foregroundStyle(Theme.secondary)
            .rotationEffect(.degrees(isOpen ? 90 : 0))
            .frame(width: 10)
    }
}

private struct PercentReadout: View {
    let value: Double?
    let history: [Double?]

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value.map { "\(Int($0.rounded()))" } ?? "—")
                    .font(.system(size: 40, weight: .light).monospacedDigit())
                if value != nil {
                    Text("%").font(.system(size: 15)).foregroundStyle(Theme.secondary)
                }
            }
            .fixedSize()
            Spacer(minLength: 0)
            InstrumentChart(lines: [.init(values: history.map { $0.map { $0 / 100 } }, color: Theme.accent)])
        }
    }
}

// MARK: - Who is using it

private struct UsageList: View {
    @EnvironmentObject private var activity: ProcessActivity
    let metric: UsageMetric

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            switch activity.state {
            case .measuring:
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    note("Measuring…")
                }
            case .unavailable:
                note("Per-app usage is unavailable on this Mac.")
            case .ready(let apps, let unreadable):
                if apps.isEmpty { note("Nothing is using it right now.") }
                ForEach(apps) { AppRow(app: $0, metric: metric) }
                note(caption + (unreadable > 0 ? " Some system processes can’t be read." : ""))
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var caption: String {
        switch metric {
        case .cpu: "Share of all cores."
        case .memory: "Memory each app holds; may not add up to the total."
        case .gpu: "Share of GPU time."
        case .network: "Wi-Fi and Ethernet, including the local network."
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10))
            .foregroundStyle(Theme.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct AppRow: View {
    @EnvironmentObject private var activity: ProcessActivity
    let app: AppUsage
    let metric: UsageMetric

    private static let visibleProcesses = 8
    private var isExpanded: Bool { activity.expandedAppID == app.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { activity.toggleApp(app.id) } label: {
                HStack(spacing: 8) {
                    icon.frame(width: 18, height: 18)
                    Text(app.name).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
                    // Network rows need the room for two values; the icon still tells.
                    if let kind, metric != .network {
                        Text(kind).font(.system(size: 10)).foregroundStyle(Theme.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    UsageValue(usage: app.usage, metric: metric).font(.system(size: 12).monospacedDigit()).fixedSize()
                    Chevron(isOpen: isExpanded)
                }
                .frame(height: 24)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityValue(isExpanded ? "expanded" : "collapsed")
            .accessibilityHint("Shows its processes")

            if isExpanded {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(app.processes.prefix(Self.visibleProcesses)) { process in
                        HStack(spacing: 6) {
                            Text(process.name).lineLimit(1).truncationMode(.middle)
                            Text(verbatim: "\(process.key.pid)").foregroundStyle(Theme.secondary).monospacedDigit()
                            Spacer(minLength: 4)
                            UsageValue(usage: process.usage, metric: metric).monospacedDigit().fixedSize()
                        }
                        .font(.system(size: 11))
                        .frame(height: 18)
                        .accessibilityElement(children: .combine)
                    }
                    if app.processes.count > Self.visibleProcesses {
                        Text("and \(app.processes.count - Self.visibleProcesses) more")
                            .font(.system(size: 10)).foregroundStyle(Theme.secondary)
                            .frame(height: 18)
                    }
                }
                .padding(.leading, 26)
                .padding(.trailing, 18)
                .padding(.bottom, 4)
            }
        }
    }

    private var kind: LocalizedStringKey? {
        switch app.kind {
        case .app: nil
        case .system: "system process"
        case .commandLine: "command line"
        }
    }

    @ViewBuilder private var icon: some View {
        switch app.kind {
        case .app(let path): Image(nsImage: AppIcons.icon(for: path)).resizable()
        case .system: Image(systemName: "gearshape").foregroundStyle(Theme.secondary)
        case .commandLine: Image(systemName: "terminal").foregroundStyle(Theme.secondary)
        }
    }
}

private struct UsageValue: View {
    let usage: UsageAmount
    let metric: UsageMetric

    var body: some View {
        switch metric {
        case .cpu, .gpu: Text(Format.share(usage.amount))
        case .memory: Text(Format.memory(UInt64(usage.amount)))
        case .network:
            HStack(spacing: 8) {
                Text("↓ \(Format.appRate(usage.amount))").foregroundStyle(Theme.accent)
                    .accessibilityLabel("download \(Format.appRate(usage.amount))")
                Text("↑ \(Format.appRate(usage.upload))").foregroundStyle(Theme.upload)
                    .accessibilityLabel("upload \(Format.appRate(usage.upload))")
            }
        }
    }
}

@MainActor
private enum AppIcons {
    private static var cache: [String: NSImage] = [:]

    static func icon(for path: String) -> NSImage {
        if let icon = cache[path] { return icon }
        let icon = NSWorkspace.shared.icon(forFile: path)
        cache[path] = icon
        return icon
    }
}

// MARK: - Drawing

private struct ReactorMark: View {
    var body: some View {
        Canvas { context, size in
            let bounds = CGRect(origin: .zero, size: size).insetBy(dx: 1, dy: 1)
            context.stroke(Path(ellipseIn: bounds), with: .color(Theme.accent), lineWidth: 1.2)
            context.stroke(Path(ellipseIn: bounds.insetBy(dx: 2.6, dy: 2.6)), with: .color(Theme.accent.opacity(0.5)),
                           style: StrokeStyle(lineWidth: 0.8, dash: [1.6, 1.4]))
            var triangle = Path()
            for step in 0..<3 {
                let angle = CGFloat.pi / 2 + CGFloat(step) * 2 * .pi / 3
                let point = CGPoint(x: bounds.midX + 3.4 * cos(angle), y: bounds.midY + 3.4 * sin(angle))
                if step == 0 { triangle.move(to: point) } else { triangle.addLine(to: point) }
            }
            triangle.closeSubpath()
            context.stroke(triangle, with: .color(Theme.accent), style: StrokeStyle(lineWidth: 1, lineJoin: .round))
        }
    }
}

/// The last 60 samples on a fixed scale, above a ruler with one tick per second.
private struct InstrumentChart: View {
    struct Line {
        /// 0...1; nil leaves a gap.
        let values: [Double?]
        let color: Color
        var isDashed = false
    }

    static let width: CGFloat = 226
    private static let plotHeight: CGFloat = 46
    private static let samples = 60
    let lines: [Line]

    var body: some View {
        Canvas { context, size in
            // Half a dot of room, so the latest value is never clipped.
            let plot = CGRect(x: 0, y: 2.5, width: size.width - 3, height: Self.plotHeight - 5)
            var midline = Path()
            midline.move(to: CGPoint(x: plot.minX, y: plot.midY))
            midline.addLine(to: CGPoint(x: plot.maxX, y: plot.midY))
            context.stroke(midline, with: .color(.primary.opacity(0.2)), lineWidth: 0.5)
            for line in lines { draw(line, in: plot, &context) }
            drawRuler(from: plot.minX, to: plot.maxX, top: Self.plotHeight + 3, &context)
        }
        .frame(width: Self.width, height: Self.plotHeight + 10)
        .accessibilityHidden(true)
    }

    private func draw(_ line: Line, in plot: CGRect, _ context: inout GraphicsContext) {
        let visible = Array(line.values.suffix(Self.samples))
        let step = plot.width / CGFloat(Self.samples - 1)
        var path = Path()
        var isConnected = false
        var latest: CGPoint?
        for (index, value) in visible.enumerated() {
            guard let value else { isConnected = false; latest = nil; continue }
            let point = CGPoint(x: plot.minX + CGFloat(Self.samples - visible.count + index) * step,
                                y: plot.maxY - CGFloat(min(max(value, 0), 1)) * plot.height)
            if isConnected { path.addLine(to: point) } else { path.move(to: point) }
            isConnected = true
            latest = point
        }
        context.stroke(path, with: .color(line.color),
                       style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round, dash: line.isDashed ? [4, 3] : []))
        if let latest {
            let dot = CGRect(x: latest.x - 2.25, y: latest.y - 2.25, width: 4.5, height: 4.5)
            context.fill(Path(ellipseIn: dot), with: .color(line.isDashed ? line.color : Theme.latest))
        }
    }

    private func drawRuler(from left: CGFloat, to right: CGFloat, top: CGFloat, _ context: inout GraphicsContext) {
        var ruler = Path()
        ruler.move(to: CGPoint(x: left, y: top))
        ruler.addLine(to: CGPoint(x: right, y: top))
        for tick in 0..<Self.samples {
            let x = left + CGFloat(tick) * (right - left) / CGFloat(Self.samples - 1)
            // Counted from "now" at the right edge.
            let isMajor = (Self.samples - 1 - tick).isMultiple(of: 15)
            ruler.move(to: CGPoint(x: x, y: top))
            ruler.addLine(to: CGPoint(x: x, y: top + (isMajor ? 6 : 3)))
        }
        context.stroke(ruler, with: .color(.primary.opacity(0.4)), lineWidth: 0.5)
    }
}

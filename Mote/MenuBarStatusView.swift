import SwiftUI

/// The compact, intrinsic-size label displayed by the app's single MenuBarExtra.
struct MenuBarStatusView: View {
    @ObservedObject var monitor: SystemMonitor

    var body: some View {
        // A status item is measured before its SwiftUI subviews are laid out.
        // Giving its root an explicit size prevents AppKit from retaining only
        // the first text view's intrinsic width (the visible "C").
        ZStack(alignment: .leading) {
            HStack(spacing: 6) {
                ResourceTripletView(
                    cpuUsage: monitor.cpuUsage,
                    memoryUsage: monitor.memoryInfo.total > 0 ? monitor.memoryInfo.usagePercentage : nil,
                    gpuUsage: monitor.gpuUsage
                )

                NetworkPulseView(
                    downloadHistory: Array(monitor.downloadHistory.suffix(NetworkPulseView.window)),
                    uploadHistory: Array(monitor.uploadHistory.suffix(NetworkPulseView.window))
                )
            }
        }
        // 3 × 19pt resource columns + 6pt gap + 34pt pulse, with small
        // breathing room on either edge. This stays stable for 0...100 and —.
        .frame(width: 101, height: 22, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary)
    }

    private var accessibilitySummary: String {
        let gpuDescription = monitor.gpuUsage.map { "\(Int($0.rounded())) percent" } ?? "unavailable"
        let download = Self.rateFormatter.string(fromByteCount: Int64(monitor.networkStats.bytesInPerSecond))
        let upload = Self.rateFormatter.string(fromByteCount: Int64(monitor.networkStats.bytesOutPerSecond))

        let cpu = monitor.cpuUsage.map { "\(Int($0.rounded())) percent" } ?? "unavailable"
        let memory = monitor.memoryInfo.total > 0 ? "\(Int(monitor.memoryInfo.usagePercentage.rounded())) percent" : "unavailable"
        let network = monitor.networkStats.isAvailable ? "download \(download) per second, upload \(upload) per second" : "network unavailable"
        return "CPU \(cpu), memory \(memory), GPU \(gpuDescription), \(network)"
    }

    private static let rateFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.countStyle = .file
        formatter.includesUnit = true
        return formatter
    }()
}

private struct ResourceTripletView: View {
    let cpuUsage: Double?
    let memoryUsage: Double?
    let gpuUsage: Double?

    var body: some View {
        HStack(spacing: 1) {
            ResourceValueView(label: "C", value: cpuUsage)
            ResourceValueView(label: "R", value: memoryUsage)
            ResourceValueView(label: "G", value: gpuUsage)
        }
    }
}

private struct ResourceValueView: View {
    let label: String
    let value: Double?

    var body: some View {
        VStack(spacing: -1) {
            Text(label)
                .font(.system(size: 7, weight: .medium))
                .foregroundStyle(.secondary)

            Text(formattedValue)
                .font(.system(size: 9, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(value == nil ? .secondary : .primary)
        }
        // Wide enough for 100 and stable for all valid values, including —.
        .frame(width: 19)
    }

    private var formattedValue: String {
        guard let value else { return "—" }
        return String(Int(min(max(value, 0), 100).rounded()))
    }
}

private struct NetworkPulseView: View {
    static let window = 24

    let downloadHistory: [UInt64?]
    let uploadHistory: [UInt64?]

    var body: some View {
        Canvas { context, size in
            let middleY = size.height / 2
            let baseline = Path { path in
                path.move(to: CGPoint(x: 0, y: middleY))
                path.addLine(to: CGPoint(x: size.width, y: middleY))
            }
            context.stroke(baseline, with: .color(.secondary.opacity(0.35)), lineWidth: 0.5)

            draw(downloadHistory, in: &context, size: size, middleY: middleY, direction: -1)
            draw(uploadHistory, in: &context, size: size, middleY: middleY, direction: 1)
        }
        .frame(width: 34, height: 18)
        .accessibilityHidden(true)
    }

    private func draw(
        _ samples: [UInt64?],
        in context: inout GraphicsContext,
        size: CGSize,
        middleY: CGFloat,
        direction: CGFloat
    ) {
        guard samples.count > 1 else { return }

        // Fixed 24-sample window: early samples sit at the right edge instead of
        // being stretched across the whole graph.
        let step = size.width / CGFloat(Self.window - 1)
        let offset = Self.window - samples.count
        let availableHeight = max(0, middleY - 1)
        var path = Path()
        var connected = false

        for (index, sample) in samples.enumerated() {
            guard let sample else { connected = false; continue }
            let x = CGFloat(offset + index) * step
            let magnitude = normalizedMagnitude(sample) * availableHeight
            let point = CGPoint(x: x, y: middleY + direction * magnitude)

            if !connected {
                path.move(to: point)
            } else {
                path.addLine(to: point)
            }
            connected = true
        }

        context.stroke(
            path,
            with: .color(.primary.opacity(0.85)),
            style: StrokeStyle(lineWidth: 1, lineCap: .round, lineJoin: .round)
        )
    }

    /// log10(1 + bytes/s) gives both directions the same finite 0...1 scale.
    private func normalizedMagnitude(_ bytesPerSecond: UInt64) -> CGFloat {
        let logarithmicValue = log10(Double(bytesPerSecond) + 1)
        return CGFloat(min(max(logarithmicValue / 9, 0), 1))
    }
}

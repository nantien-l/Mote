import AppKit
import Combine

/// Which section is open, and who is using that resource.
@MainActor
final class ProcessActivity: ObservableObject {
    enum State {
        case measuring
        case ready([AppUsage], unreadable: Int)
        case unavailable
    }

    @Published private(set) var expandedMetric: UsageMetric?
    @Published private(set) var state = State.measuring
    @Published private(set) var expandedAppID: String?

    /// Sampling needs both an open panel and an open section.
    var isPanelOpen = false {
        didSet { if isPanelOpen != oldValue { restart() } }
    }

    private let sampler = ProcessSampler()
    private var sampling: Task<Void, Never>?
    private var nettop: NettopStream?

    func toggle(_ metric: UsageMetric) {
        expandedMetric = expandedMetric == metric ? nil : metric
        expandedAppID = nil
        restart()
    }

    func toggleApp(_ id: String) {
        expandedAppID = expandedAppID == id ? nil : id
    }

    private func restart() {
        let previous = sampling
        previous?.cancel()
        sampling = nil
        nettop?.stop()
        nettop = nil
        state = .measuring
        guard isPanelOpen, let metric = expandedMetric else { return }

        let stream = metric == .network ? NettopStream() : nil
        nettop = stream
        sampling = Task { [weak self, sampler] in
            await previous?.value
            await sampler.reset()
            while !Task.isCancelled {
                let result = await sampler.sample(metric, nettop: stream, foregroundApps: Self.foregroundApps())
                guard !Task.isCancelled, let self else { return }
                var interval = 2
                switch result {
                case .measuring:
                    self.state = .measuring
                    interval = 1 // So the list does not take long to appear.
                case .ready(let apps, let unreadable): self.state = .ready(apps, unreadable: unreadable)
                case .unavailable: self.state = .unavailable
                }
                try? await Task.sleep(for: .seconds(interval))
            }
        }
    }

    private static func foregroundApps() -> [Int32: String] {
        var result: [Int32: String] = [:]
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            if let path = app.bundleURL?.path { result[app.processIdentifier] = path }
        }
        return result
    }
}

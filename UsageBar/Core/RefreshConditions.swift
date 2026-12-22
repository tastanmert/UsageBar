import AppKit
import Network
import Observation

/// Whether reading usage can work at all right now: the Mac is awake and has a network path. While
/// it cannot, background rounds are not started (each one launches every provider's CLI), and one
/// round runs when it can again.
@MainActor
@Observable
final class RefreshConditions {
    static let shared = RefreshConditions()

    /// No network path. The panel says so once, in place of a failure on every card.
    private(set) var offline = false
    @ObservationIgnored private(set) var asleep = false
    /// The lid opened and the settle time is running. A network that comes and goes during a dark
    /// wake does not set it, so the Mac still counts as asleep then.
    @ObservationIgnored private var waking = false
    @ObservationIgnored private var onResume: (() -> Void)?
    @ObservationIgnored private var resumeTask: Task<Void, Never>?
    @ObservationIgnored private let monitor = NWPathMonitor()

    /// Wi-Fi comes back a few seconds after the lid opens; a round started before that fails.
    static let settle: Duration = .seconds(3)

    var allowsBackgroundReads: Bool { !asleep && !offline }

    private init() {}

    func start(onResume: @escaping () -> Void) {
        guard self.onResume == nil else { return }
        self.onResume = onResume
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { RefreshConditions.shared.willSleep() }
        }
        center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { RefreshConditions.shared.didWake() }
        }
        monitor.pathUpdateHandler = { path in
            let offline = path.status == .unsatisfied
            Task { @MainActor in RefreshConditions.shared.pathChanged(offline: offline) }
        }
        monitor.start(queue: DispatchQueue(label: "\(BrandPaths.reverseDNS).network-path", qos: .utility))
    }

    private func willSleep() {
        resumeTask?.cancel()
        waking = false
        asleep = true
    }

    private func didWake() {
        waking = true
        scheduleResume()
    }

    private func pathChanged(offline now: Bool) {
        guard now != offline else { return }
        offline = now
        if now {
            if !waking { resumeTask?.cancel() }
            // The menu bar dims with the panel's notice, not at the next round.
            UsageStore.shared.onChange?()
        } else { scheduleResume() }
    }

    /// Awake and online again: one round, a moment later, however many of the two came back.
    private func scheduleResume() {
        resumeTask?.cancel()
        resumeTask = Task {
            try? await Task.sleep(for: Self.settle)
            guard !Task.isCancelled else { return }
            if waking { asleep = false }
            waking = false
            guard allowsBackgroundReads else { return }
            onResume?()
        }
    }
}

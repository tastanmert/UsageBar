import Foundation
import Observation

/// Drives the panel's Usage tab: the priced samples and the scan state.
///
/// The scan runs when the tab is opened, and in the background on the quota poll's cycle at most
/// every `TokenScanCadence.maxAge`, so `~/.usagebar/project-cost.json` (the only thing a background
/// scan is for) stays current with no surface open. Unchanged files are not reopened, so a scan
/// with nothing new costs a directory walk.
@MainActor
@Observable
final class TokenStatsStore {
    static let shared = TokenStatsStore()

    private(set) var isScanning = false
    /// True until the first scan of this app run has produced numbers - what separates "nothing
    /// found" from "not looked yet" for the empty state.
    private(set) var hasScanned = false

    private var samples: [TokenSample] = []
    /// The Usage tab's input: every sample priced per day, project, provider and model.
    private(set) var usageCells: [UsageBreakdown.Cell] = [] {
        didSet { breakdowns = [:] }
    }
    /// The breakdowns drawn since the last scan. The tab asks on every redraw, and one walks every
    /// cell of the history.
    @ObservationIgnored private var breakdowns: [BreakdownKey: UsageBreakdown] = [:]
    private struct BreakdownKey: Hashable {
        var group: UsageBreakdown.Group
        var range: TokenStatsRange
        var today: Int
    }
    /// When the last scan began, for the background cadence (`refreshIfStale`). Any visit's scan
    /// counts, so opening the tab pushes the next background one back.
    private var lastScanStart: Date?

    private init() {}

    /// Incrementally rescan the transcripts. Safe to call on every tab visit: unchanged files are
    /// not reopened, so a repeat visit costs a directory walk.
    func refresh() {
        guard !isScanning else { return }
        // Demo mode must never read the machine's real transcripts: the fixtures exist so a
        // marketing screenshot shows a plausible fleet, not this laptop's projects.
        guard !DemoUsage.isActive else {
            samples = DemoUsage.tokenSamples()
            usageCells = Self.cells(samples)
            hasScanned = true
            return
        }
        lastScanStart = Date()
        isScanning = true
        TokenStatsEngine.shared.scan { scanned in
            // Each working directory folded into the project it belongs to (UsageProjectFolding),
            // here on the scan's own thread: the folding asks the disk about every directory, and
            // that must not run on the main thread (tests/run-mainio-tests.sh).
            let cells = UsageProjectFolding.live.apply(to: Self.cells(scanned))
            Task { @MainActor [weak self] in
                guard let self else { return }
                samples = scanned
                usageCells = cells
                CostSnapshotWriter.publish(samples: scanned)
                isScanning = false
                hasScanned = true
            }
        }
    }

    /// The background half: called on every quota poll (`UsageStore.refresh`), scans only when the
    /// last scan began at least `TokenScanCadence.maxAge` ago. A scan already running is left alone
    /// by `refresh`'s own guard.
    func refreshIfStale(now: Date = Date()) {
        guard TokenScanCadence.isDue(lastStart: lastScanStart, now: now) else { return }
        refresh()
    }

    func usage(group: UsageBreakdown.Group, range: TokenStatsRange) -> UsageBreakdown {
        let cells = usageCells  // read even on a hit, so the view redraws when a scan lands
        let key = BreakdownKey(group: group, range: range, today: LocalDayStamper.today())
        if let known = breakdowns[key] { return known }
        // Every row: the Usage tab's table scrolls instead of pooling the tail into "N more".
        let made = UIPerf.measure("usage.breakdown") {
            UsageBreakdown.make(cells: cells, group: group, dayCount: range.dayCount, today: key.today, limit: nil)
        }
        breakdowns[key] = made
        return made
    }

    nonisolated private static func cells(_ samples: [TokenSample]) -> [UsageBreakdown.Cell] {
        tokenStatsCostCells(samples: samples.map(\.ffi)).map {
            UsageBreakdown.Cell(day: Int($0.day), project: $0.project, providerID: $0.providerId, model: $0.model,
                                cost: $0.cost, tokens: TokenTotals($0.tokens).total, output: TokenTotals($0.tokens).output)
        }
    }
}

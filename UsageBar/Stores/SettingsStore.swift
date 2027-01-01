import Foundation
import Observation

/// User preferences, persisted to UserDefaults. Shared singleton so the popover, settings window, and
/// status item all read the same state.
@MainActor
@Observable
final class SettingsStore {
    static let shared = SettingsStore()

    /// Provider ids the user has enabled (default: all shipped providers).
    var enabledProviders: Set<String> {
        didSet { UserDefaults.standard.set(Array(enabledProviders), forKey: "enabledProviders") }
    }

    /// Per-account display-name overrides, keyed by account id.
    var accountLabels: [String: String] {
        didSet { UserDefaults.standard.set(accountLabels, forKey: "accountLabels") }
    }

    /// The user's custom card order (account ids). Empty = discovery order. Applied everywhere (popover,
    /// dashboard, menu bar) so drag-reordering the cards reorders the whole app consistently.
    var accountOrder: [String] {
        didSet {
            UserDefaults.standard.set(accountOrder, forKey: "accountOrder")
            UsageStore.shared.onChange?()   // keep the AppKit menu-bar order in sync
        }
    }

    /// The user's own order for the SESSION board, by project directory (`SessionBoardOrder` says
    /// why it is not by session). Empty = the board sits in the seats it took, which is where it
    /// sits until a card is dragged.
    ///
    /// KEPT WHEN THE STATE SORT TAKES OVER, never erased by it: the switch below is a changeover
    /// between two orders, and an arrangement thrown away by flipping a switch would be one the
    /// hand has to build again to get back to.
    ///
    /// Persisted, unlike the board's filter one file over: the filter is a question asked while
    /// looking ("what is actually connected to me?"), this is an arrangement somebody made and
    /// expects to find again after a restart, and after the sessions that were in it have ended.
    var sessionBoardOrder: [String] {
        didSet { SessionBoardOrder.save(sessionBoardOrder, to: .standard) }
    }

    /// WHICH OF THE BOARD'S TWO ORDERS IS GOVERNING IT: the state sort, asked afresh whenever the
    /// board is opened, or the user's own hand. On, an opening surface seats the board by what the
    /// sessions are doing at that moment (what needs somebody first) and it then holds those seats
    /// for as long as it is up (`SessionRosterStore.seatingOnOpen`); off, the board holds the seats
    /// it has and the arrangement that was dragged into them.
    ///
    /// A MODE RATHER THAN AN ACTION (2026-08-15). It was a button that sorted once, which is a
    /// control whose whole effect is over the instant it is pressed: a session that started waiting
    /// a minute later sat wherever it happened to sit, and the only way to see the board as it stood
    /// was to press again. A switch that is ON has to keep being true of every board handed over,
    /// so the sort is asked again at each opening rather than only at the one press.
    ///
    /// AND THE HAND TAKES IT BACK BY USING IT: dragging a card while this is on turns it off
    /// (`sessionsReorderGesture`), because a board that re-sorted itself out from under a drag would
    /// be answering two owners at once. Owner's ruling, and the reason the arrangement above is
    /// remembered rather than erased: the switch is how you change your mind, in either direction.
    var sessionBoardSortsByState: Bool {
        didSet {
            UserDefaults.standard.set(sessionBoardSortsByState, forKey: "sessionBoardSortsByState")
        }
    }

    /// Accounts hidden from the menu-bar strip (empty = all shown). Stored as a hidden-set so new
    /// accounts default to visible.
    var menuBarHiddenAccounts: Set<String> {
        didSet { UserDefaults.standard.set(Array(menuBarHiddenAccounts), forKey: "menuBarHiddenAccounts") }
    }

    /// Accounts the user hid from the panel (its Customize button). They are still read, still
    /// notify and still count for the menu bar and the CLI.
    var panelHiddenAccounts: Set<String> {
        didSet { UserDefaults.standard.set(Array(panelHiddenAccounts), forKey: "panelHiddenAccounts") }
    }

    /// Where the user put the panel's cards (Customize): account ids, column by column. Empty: the
    /// panel arranges them itself (`BrimCardPacking.best`). Not under "panelColumns": that was an older
    /// choice, and `BrimSettingsPrefs` clears it at every launch.
    var panelColumns: [[String]] {
        didSet { UserDefaults.standard.set(panelColumns, forKey: "panelCardColumns") }
    }

    /// Accounts the user switched off entirely: not polled, no card, no menu-bar segment, skipped
    /// by the `usagebar` CLI (excluded from the snapshot). Stored as a disabled-set so new accounts
    /// default to on.
    var disabledAccounts: Set<String> {
        didSet {
            UserDefaults.standard.set(Array(disabledAccounts), forKey: "disabledAccounts")
            UsageStore.shared.onChange?()
        }
    }

    /// Show meters as used vs remaining.
    var displayMode: DisplayMode {
        didSet {
            UserDefaults.standard.set(displayMode.rawValue, forKey: "displayMode")
            // The menu-bar strip is AppKit - it only repaints on `onChange`, not via SwiftUI
            // observation, so toggling used/remaining must nudge it or it keeps the old direction.
            UsageStore.shared.onChange?()
            // The status line reads the mode from the snapshot; republish (no refetch).
            UsageStore.shared.republishSnapshot()
        }
    }

    /// One menu-bar segment per account, or one per provider summing its accounts (see
    /// `MenuBarLayout`).
    var menuBarLayout: MenuBarLayout {
        didSet {
            UserDefaults.standard.set(menuBarLayout.rawValue, forKey: "menuBarLayout")
            // The strip is AppKit - it repaints on `onChange`, not through SwiftUI observation.
            UsageStore.shared.onChange?()
        }
    }

    /// Minutes between background refreshes.
    var refreshIntervalMinutes: Int {
        didSet {
            UserDefaults.standard.set(refreshIntervalMinutes, forKey: "refreshIntervalMinutes")
            UsageStore.shared.rescheduleRefresh()
            UsageStore.shared.republishSnapshot()
        }
    }

    /// Valid options for `refreshIntervalMinutes` and the shared nonisolated clamp for off-main
    /// readers (such as `GeminiProvider.fetchUsage`) that read directly from `UserDefaults`.
    nonisolated static let refreshIntervalOptions = [2, 5, 15, 30]
    nonisolated static let defaultRefreshIntervalMinutes = 2

    nonisolated static func clampedRefreshIntervalMinutes(_ raw: Int) -> Int {
        refreshIntervalOptions.contains(raw) ? raw : defaultRefreshIntervalMinutes
    }

    nonisolated static func storedRefreshIntervalMinutes(_ defaults: UserDefaults = .standard) -> Int {
        clampedRefreshIntervalMinutes(defaults.integer(forKey: "refreshIntervalMinutes"))
    }

    /// UI language override; nil follows the system locale.
    var languageOverride: String? {
        didSet { AppLocale.override = languageOverride }
    }

    /// Whether the usage panel is pinned as an always-on-top floating window (vs the transient popover).
    /// The window's position is persisted separately by AppKit's frame autosave.
    var isUsagePanelPinned: Bool {
        didSet { UserDefaults.standard.set(isUsagePanelPinned, forKey: "isUsagePanelPinned") }
    }

    /// The pinned panel draws a behind-window glass (desktop vibrancy) base instead of a solid one.
    /// The fleet gauge (cross-account weekly pool + pace forecast) above the cards.
    var showFleetGauge: Bool {
        didSet { UserDefaults.standard.set(showFleetGauge, forKey: "showFleetGauge") }
    }

    /// Notify when the whole machine's CPU stays above the line for half a minute, naming the
    /// project behind it (CPUAlertLogic.swift, which reads the same key). On by default.
    var cpuAlertEnabled: Bool {
        didSet { UserDefaults.standard.set(cpuAlertEnabled, forKey: CPUAlertLogic.enabledKey) }
    }

    /// Notify when any one process holds 80% of a core for 15 minutes, and again when it calms
    /// down (ProcessCPUWatchLogic.swift, which reads the same key). On by default.
    var processCPUAlertEnabled: Bool {
        didSet { UserDefaults.standard.set(processCPUAlertEnabled, forKey: ProcessCPUWatchLogic.enabledKey) }
    }

    /// Banners for sustained system load or low free memory; health reporting stays active.
    var hostHealthAlertEnabled: Bool {
        didSet { UserDefaults.standard.set(hostHealthAlertEnabled, forKey: HostHealthLogic.alertEnabledKey) }
    }

    /// Status line renders the full quota line (bars + resets) even when wrapping a custom
    /// status line - for people who drop their own quota rendering and rely on UsageBar's.
    /// Off = the minimal signal, which never disturbs a layout someone else designed.
    var statuslineFullQuota: Bool {
        didSet {
            UserDefaults.standard.set(statuslineFullQuota, forKey: "statuslineFullQuota")
            // The CLI learns this from the snapshot; republish (no refetch) so it's immediate.
            UsageStore.shared.republishSnapshot()
        }
    }

    var isPanelTranslucent: Bool {
        didSet { UserDefaults.standard.set(isPanelTranslucent, forKey: "isPanelTranslucent") }
    }

    /// Which window the fleet gauge and the menu-bar numbers lead with (see GaugeFocus).
    var gaugeFocus: GaugeFocus {
        didSet {
            UserDefaults.standard.set(gaugeFocus.rawValue, forKey: "gaugeFocus")
            UsageStore.shared.onChange?()          // the AppKit strip repaints only on a nudge
            UsageStore.shared.republishSnapshot()  // the CLI's fleet line follows the same focus
        }
    }

    private init() {
        let defaults = UserDefaults.standard
        enabledProviders = defaults.stringArray(forKey: "enabledProviders").map(Set.init)
            ?? ProviderCatalog.defaultEnabled
        accountLabels = (defaults.dictionary(forKey: "accountLabels") as? [String: String]) ?? [:]
        accountOrder = defaults.stringArray(forKey: "accountOrder") ?? []
        // Held in a local as well because the switch below is read off it, and a property cannot be
        // read back until every one of them has a value.
        let arrangement = SessionBoardOrder.load(from: defaults)
        sessionBoardOrder = arrangement
        // NEVER CHOSEN IS READ OFF THE BOARD ITSELF. A machine that already has an arrangement was
        // dragged by hand while the state sort was a button, so it starts with the switch off and
        // finds that arrangement exactly where it left it; one that has none starts with it on,
        // which is what its board did at every launch before the switch existed. Either way the
        // first draw after an update is the order the user last saw, which is the only reading that
        // does not move a board behind somebody's back.
        sessionBoardSortsByState = defaults.object(forKey: "sessionBoardSortsByState") as? Bool
            ?? arrangement.isEmpty
        menuBarHiddenAccounts = Set(defaults.stringArray(forKey: "menuBarHiddenAccounts") ?? [])
        panelHiddenAccounts = Set(defaults.stringArray(forKey: "panelHiddenAccounts") ?? [])
        panelColumns = defaults.array(forKey: "panelCardColumns") as? [[String]] ?? []
        disabledAccounts = Set(defaults.stringArray(forKey: "disabledAccounts") ?? [])
        displayMode = DisplayMode(rawValue: defaults.string(forKey: "displayMode") ?? "") ?? .remaining
        // POOLED IS THE DEFAULT (owner ruling, 2026-08-12): the bar is asked "how much is left",
        // and one figure per provider answers it at a glance where N marks ask the reader to add
        // up. `nil` here is "never chosen", not "chose accounts" - this key is written only by the
        // Display pane's picker (property observers do not run during init), so flipping the
        // fallback moves everyone who never expressed a preference and nobody who did.
        menuBarLayout = MenuBarLayout(rawValue: defaults.string(forKey: "menuBarLayout") ?? "")
            ?? .pooled
        // Clamp to the picker's options (2, 5, 15, 30 min) so an unset key or a legacy 1/60 value
        // lands on the 2-minute default rather than leaving the picker blank. Overlap is guarded
        // by isRefreshing.
        let interval = defaults.integer(forKey: "refreshIntervalMinutes")
        refreshIntervalMinutes = [2, 5, 15, 30].contains(interval) ? interval : 2
        languageOverride = AppLocale.override
        isUsagePanelPinned = defaults.bool(forKey: "isUsagePanelPinned")
        showFleetGauge = defaults.object(forKey: "showFleetGauge") as? Bool ?? true
        cpuAlertEnabled = CPUAlertLogic.isEnabled(defaults)
        processCPUAlertEnabled = ProcessCPUWatchLogic.isEnabled(defaults)
        let hostAlerts = HostHealthLogic.alertsEnabled(defaults)
        hostHealthAlertEnabled = hostAlerts
        // Property observers do not run in init. Seed once, preserving earlier CPU-alert opt-outs.
        defaults.set(hostAlerts, forKey: HostHealthLogic.alertEnabledKey)
        statuslineFullQuota = defaults.bool(forKey: "statuslineFullQuota")
        // ALL THREE REMEMBERED COUNTS COME BACK THROUGH THE ONE RULE
        // (`PanelGeometry.storedColumns`): clamped into the range the picker still offers, and
        // anything that is not a count at all read as auto. A stored number past the highest tile
        // has to come back to that tile rather than to a count nothing can select - the compact
        // list used to go up to four - and the cards' own count was the last one still spelling
        // that rule by hand, which made a four-column machine that had once seen a wider ladder
        // land on auto where its neighbours landed on the widest tile.
        isPanelTranslucent = defaults.object(forKey: "isPanelTranslucent") as? Bool ?? true
        gaugeFocus = GaugeFocus(rawValue: defaults.string(forKey: "gaugeFocus") ?? "") ?? .all
    }

    func isEnabled(_ providerID: String) -> Bool { enabledProviders.contains(providerID) }

    func setEnabled(_ providerID: String, _ on: Bool) {
        if on { enabledProviders.insert(providerID) } else { enabledProviders.remove(providerID) }
    }

    func isAccountEnabled(_ accountID: String) -> Bool { !disabledAccounts.contains(accountID) }

    func setAccountEnabled(_ accountID: String, _ on: Bool) {
        if on { disabledAccounts.remove(accountID) } else { disabledAccounts.insert(accountID) }
    }

    func isShownInMenuBar(_ accountID: String) -> Bool { !menuBarHiddenAccounts.contains(accountID) }

    /// Sort account ids by the saved custom order; ids not in the order keep their input order at the end.
    func orderedAccountIDs(_ ids: [String]) -> [String] {
        let rank = Dictionary(accountOrder.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return ids.enumerated().sorted { lhs, rhs in
            let lr = rank[lhs.element] ?? Int.max
            let rr = rank[rhs.element] ?? Int.max
            return lr == rr ? lhs.offset < rhs.offset : lr < rr
        }.map(\.element)
    }

    /// Forget everything this store remembers about ONE account - the user removed it (its config
    /// home went to the Trash, see RemoveAccountAction).
    ///
    /// All six collections in one pass, through the value that names them together
    /// (`AccountSettingsTraces`), because an account id is derived from its config home's name: a
    /// later `~/.claude3` IS `claude:.claude3` again, and would inherit whatever this forgot.
    func forgetAccount(_ accountID: String) {
        let next = AccountSettingsTraces(labels: accountLabels, order: accountOrder,
                                         menuBarHidden: menuBarHiddenAccounts,
                                         disabled: disabledAccounts,
                                         panelHidden: panelHiddenAccounts,
                                         panelColumns: panelColumns).forgetting(accountID)
        accountLabels = next.labels
        accountOrder = next.order
        menuBarHiddenAccounts = next.menuBarHidden
        disabledAccounts = next.disabled
        panelHiddenAccounts = next.panelHidden
        panelColumns = next.panelColumns
    }

    /// The effective display label for an account (override or the provider default).
    func displayLabel(accountID: String, fallback: String) -> String {
        let override = accountLabels[accountID]?.trimmingCharacters(in: .whitespaces)
        return (override?.isEmpty == false) ? override! : fallback
    }
}

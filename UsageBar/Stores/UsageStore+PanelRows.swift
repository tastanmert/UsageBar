import Foundation

// What the panel draws between two published snapshots. The panel, its menu and Settings read the
// snapshot document, and that is written once a round, at the end: with nothing else feeding them
// they said "Reading usage…" after every restart until the slowest CLI had answered, and later held
// every fresh number back for the slowest account of the round.

extension UsageStore {
    /// The document the app last wrote, from the run before this one, until this run has its own.
    /// In memory only: the file is not touched, so a settings flip cannot republish old readings.
    func showLastPublished() async {
        guard !DemoUsage.isActive else { return }
        let saved = await Task.detached(priority: .userInitiated) { UsageSnapshot.saved() }.value
        guard var saved, publishedSnapshot == nil else { return }
        let settings = SettingsStore.shared
        saved.accounts.removeAll { !settings.isEnabled($0.provider) || !settings.isAccountEnabled($0.id) }
        guard !saved.accounts.isEmpty else { return }
        showInPanel(saved)
        onChange?()
    }

    /// One account's fresh row in place of the one on screen. An account the document does not list
    /// yet waits for the round's end, so a first start does not build the panel card by card.
    func showLanded(_ row: AccountUsage) {
        guard var shown = publishedSnapshot,
              let index = shown.accounts.firstIndex(where: { $0.id == row.id }) else { return }
        let home = shown.accounts[index].launchHome
        guard let fresh = UsageSnapshot.make(
            accounts: [displayLabeled(row)], launchHomes: home.map { [row.id: $0] } ?? [:],
            resetStates: [row.id: RedeemAction.offer(for: row).stateName]).accounts.first else { return }
        shown.accounts[index] = fresh
        showInPanel(shown)
    }

    /// Balances read behind the round that brought the limits (GeminiProvider.refreshBalances). A
    /// read that came back empty leaves the last one standing until the next round's.
    func landBalances(accountID: String, credit: CodexCredit?, colabUnits: Double?) {
        guard let row = accounts.first(where: { $0.id == accountID }),
              credit != nil || colabUnits != nil else { return }
        guard (credit ?? row.codexCredit) != row.codexCredit
            || (colabUnits ?? row.colabComputeUnits) != row.colabComputeUnits else { return }
        updateBalances(accountID: accountID, credit: credit, colabUnits: colabUnits)
        if let landed = accounts.first(where: { $0.id == accountID }) { showLanded(landed) }
        onChange?()
    }
}

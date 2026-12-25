import Foundation

/// The app's one store, wired to the real reader. Apart from FlowCreditsStore so that file (and
/// its tests) needs nothing from the account models.
extension FlowCreditsStore {
    static let shared = FlowCreditsStore(
        fetch: { mayRenew in
            let renew: @Sendable () async -> Void = { await FlowSessionRenewer.renew() }
            return await FlowCreditsFetch.fetch(connected: { FlowCreditsFetch.isConnected() }, jar: FlowCreditsFetch.jar,
                                                renew: mayRenew ? renew : nil)
        },
        clearSession: { await FlowCreditsFetch.clearSession() },
        closeSignIn: { ConsoleSignInWindowController.flow.window?.close() })

    /// What the card draws: the demo panel has its own balance and never a real one.
    var shownState: FlowCredits.State {
        DemoUsage.isActive ? .ready(FlowCredits.Reading(credits: 860, email: nil, renewsAt: .now + 23 * 86_400 + 3600), readAt: .now, stale: false) : state
    }

    /// Flow is signed in to another Google account than the card's.
    var isDifferentAccount: Bool {
        guard case .ready(let reading, _, _) = shownState else { return false }
        let card = UsageStore.shared.accounts.first { $0.id == GeminiProvider.accountID }?.accountEmail
        return ConsoleAccounts.emailsMatch(reading.email, card) == false
    }
}

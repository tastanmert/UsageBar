import Foundation

/// Which accounts one refresh round reads. Pure, so tests/probecadence pins the merging: requests
/// that arrive while a round is out are folded into one follow-up.
struct RefreshScope: Equatable, Sendable {
    /// Only these accounts (a switch flipped in Settings, a rename); nil reads every account the
    /// cadence finds due.
    var accounts: Set<String>?
    /// An account whose reading landed at or after this is left alone: a click during a running
    /// round asks for what that round has not read, not for all of it a second time.
    var unlessReadSince: Date?

    static let all = RefreshScope()

    /// The scope that satisfies both requests: a limit survives only when both sides carry it.
    func merged(with other: RefreshScope) -> RefreshScope {
        RefreshScope(
            accounts: accounts.flatMap { mine in other.accounts.map { mine.union($0) } },
            unlessReadSince: unlessReadSince.flatMap { mine in other.unlessReadSince.map { max(mine, $0) } })
    }

    func reads(_ id: String, previous: AccountUsage?) -> Bool {
        if let accounts, !accounts.contains(id) { return false }
        guard let unlessReadSince, let previous, ProbeCadence.landed(previous) else { return true }
        return previous.refreshedAt < unlessReadSince
    }
}

/// A provider whose every account failed is asked again after 1, 2, 4, then 8 minutes instead of on
/// every tick (2026-12-22: 65 rounds in a row, four CLIs each, all failed while the network was
/// away). One good reading ends it. Kept per provider, so an outage at one does not slow another.
/// A click, and the network coming back, read regardless.
struct ProviderOutage: Equatable, Sendable {
    static let firstWait: TimeInterval = 60
    static let longestWait: TimeInterval = 8 * 60
    /// The tick meant to end a wait must not be refused for arriving a moment early.
    static let slack: TimeInterval = 5

    private var streaks: [String: Int] = [:]
    private var until: [String: Date] = [:]

    static func wait(streak: Int) -> TimeInterval {
        guard streak > 0 else { return 0 }
        return min(firstWait * pow(2, Double(min(streak, 10) - 1)), longestWait)
    }

    /// One round's outcome for a provider: how many of its accounts were read and how many failed.
    mutating func note(_ provider: String, read: Int, failed: Int, now: Date) {
        guard read > 0 else { return }
        guard failed == read else {
            streaks[provider] = nil
            until[provider] = nil
            return
        }
        let streak = (streaks[provider] ?? 0) + 1
        streaks[provider] = streak
        until[provider] = now.addingTimeInterval(Self.wait(streak: streak) - Self.slack)
    }

    func holds(_ provider: String, now: Date) -> Bool { until[provider].map { now < $0 } ?? false }
}

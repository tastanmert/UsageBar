import Foundation

// What started each refresh round and how long it held the spinner (B-1745), on the same channel
// as each probe's own line (ProbeCadence.log).

/// What asked for a round. `user` is every user-initiated caller (the refresh button, a renewal,
/// a redeem, adding or removing an account); `other` is every background caller this store does
/// not name itself (the early-start nudge on wake and at the end of quiet hours, settings toggles).
enum RefreshTrigger: String {
    case timer, retry, watcher, queued, user, other
    /// The Mac woke or the network came back (RefreshConditions).
    case resume

    /// Started by a clock rather than by something that happened.
    var isClock: Bool { self == .timer || self == .retry }
}

extension UsageStore {
    /// Dev and other unshipped builds keep their own log, as the process CPU log does: a test
    /// window's accounts must not read as the installed app's in `logs/refresh.log`.
    nonisolated static func refreshLogFile(unshipped: Bool) -> URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
            unshipped ? "\(BrandPaths.stateDirName)/logs-dev/refresh.log" : "\(BrandPaths.stateDirName)/logs/refresh.log")
    }

    func logRound(_ trigger: RefreshTrigger, since start: Date, results: [AccountUsage]) {
        for result in results {
            var next = refreshFailureLog
            guard let line = next.transition(accountID: result.id, error: result.error,
                                                         failed: result.lastRefreshFailed || result.error != nil, now: Date()) else { continue }
            do {
                try RefreshFailureLog.append(line, to: Self.refreshLogFile(unshipped: BuildVariant.isUnshipped))
                refreshFailureLog = next
            } catch { ProbeCadence.log.error("could not write refresh log: \(error.localizedDescription)") }
        }
        let ms = Int(Date().timeIntervalSince(start) * 1000)
        let claude = results.filter { $0.providerID == ClaudeAccounts.providerID }.count
        let others = results.count - claude
        let failed = results.filter { $0.error != nil }.count
        ProbeCadence.log.notice("round trigger=\(trigger.rawValue, privacy: .public) ms=\(ms, privacy: .public) claude=\(claude, privacy: .public) codex=\(others, privacy: .public) failed=\(failed, privacy: .public)")
    }
}

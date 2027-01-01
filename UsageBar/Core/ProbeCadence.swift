import Darwin
import Foundation
import os

// Which accounts a background refresh round probes, and in what order (2026-09-27, owner report:
// five `claude -p /usage` running at once, each 23-42% CPU and about 340 MB).
//
// WHY ONE PROBE IS EXPENSIVE: in print mode `/usage` also builds its "What's contributing to your
// limits usage?" section by scanning every session transcript written in the last 7 days under the
// account's `projects` directory, and the UsageBar-managed homes usually share that directory through
// a symlink. Measured on CC 2.1.283: 6.4 to 7.5 CPU seconds per probe at load 40, against 0.7 for a
// start that signs in and runs no command. No flag keeps the three windows and drops the scan
// (`--bare` never reads OAuth, `--disable-slash-commands` disables `/usage` itself); what does is an
// empty config home with the Keychain lookup kept on the account (`ClaudeUsageCLI.probeHomeRoot`,
// about 0.6 CPU seconds, 2026-09-27). Five Claude probes at once cost 56.7 CPU seconds and 1.7 GB
// together, the same five one after another 40.8 seconds and one process's worth of memory, so
// Claude still runs serially (two lanes beside a slow one, live accounts first).
//
// SINGLE CADENCE RULE: every Claude, Gemini and ElevenLabs account is read automatically at the
// user's chosen refresh interval: the timer's own round reads them all, and a round between two
// ticks (a retry, a queued one, a repeat click) leaves an account alone until the whole interval has
// passed (`minimumAge`). Codex keeps being read in every round. Server protection stays on top: a
// server-stated 429 window holds the account completely, and for an hour after it (`cooling`) the
// account is read about every 15 minutes at most (`coolingInterval`).
//
// WHAT A SHORT INTERVAL COSTS: every `agy usage` first starts all of the user's MCP servers and has no
// switch that skips them, 4.3 CPU seconds a read; once a minute that was nine tenths of what
// UsageBar's child processes cost (2026-12-25). The shortest interval offered is two minutes.
enum ProbeCadence {
    /// The refresh's own channel (B-1745): one line per probe here, one per round in the store.
    /// `log show --predicate 'subsystem == "app.usagebar.UsageBar" AND category == "poll"'` then answers
    /// which account held a round, for how long, and what asked for it. Ids only ("claude:.claude3",
    /// the config dir's name); never an email or anything from a credential.
    static let log = Logger(subsystem: BrandPaths.appBundleID, category: "poll")

    /// Floor between automatic reads during the hour after a server-stated 429 window (`cooling`).
    /// A minute under fifteen: `refreshedAt` is stamped when a read ends, so at exactly fifteen the
    /// tick a quarter of an hour later would find it seconds too young.
    static let coolingInterval: TimeInterval = 14 * 60

    /// Providers gated by `minimumAge(interval:)`. Codex is omitted so it keeps being read in every
    /// round, as today.
    static let gatedProviders: Set<String> = ["claude", "gemini", "elevenlabs"]

    /// The least age at which the timer's round reads an account again. Only for a click or a queued
    /// round that read it moments before the tick; well under what is left of the shortest interval
    /// after the slowest read (2 minutes less 90 seconds), so a slow read never skips the next tick.
    static let tickFloor: TimeInterval = 20

    /// Minimum age before an automatic round reads an account again. The timer's round is the chosen
    /// interval, so it reads everything; any other round must not bring a healthy account forward (a
    /// failed provider's retry comes after 60 seconds, and would otherwise read Claude with it).
    static func minimumAge(interval: TimeInterval, tick: Bool) -> TimeInterval {
        tick ? tickFloor : interval
    }

    /// Whether this round probes one account.
    static func isDue(userInitiated: Bool, previous: AccountUsage?, now: Date,
                      minimumAge: TimeInterval) -> Bool {
        if userInitiated { return true }
        // Never read, or the last read did not land: the failure-retry ladder sets the pace then.
        guard let previous, landed(previous) else { return true }
        let age = now.timeIntervalSince(previous.refreshedAt)
        if age < 0 || age >= minimumAge { return true }
        return resetPassed(since: previous, now: now)
    }

    /// Whether a previous row is a reading that landed, so the cadence may skip the account.
    static func landed(_ previous: AccountUsage) -> Bool {
        previous.error == nil && !previous.lastRefreshFailed && !previous.isStale
            && !previous.metrics.isEmpty
    }

    /// A window whose reset time fell between the last reading and now reads 0% today while the
    /// card still shows the old number.
    static func resetPassed(since previous: AccountUsage, now: Date) -> Bool {
        previous.metrics.contains { metric in
            guard let resets = metric.resetsAt else { return false }
            return resets > previous.refreshedAt && resets <= now
        }
    }

    /// Account ids that a live supervised session is running on (`readLiveSessions`). An unknown
    /// read keeps whatever it could read: this only orders and paces probes, it never fills an account.
    static func liveAccountIDs(dir: URL = supervisorStateDir,
                               isAlive: (pid_t) -> Bool = { supervisorPresenceIsLive(pid: $0) })
        -> Set<String> {
        Set(readLiveSessions(dir: dir, isAlive: isAlive).counts.keys)
    }

    /// One provider's accounts for this round. `serial` (Claude) probes one account at a time (a
    /// second beside a slow one, see `lanes`), live accounts first and only the ones due; an account
    /// skipped here keeps last round's row through the store's carry (AccountRowCarry.swift). Other
    /// providers fetch due accounts concurrently; Codex is not gated and runs every round.
    static func fetchRound(_ provider: any UsageProvider, active: [ProviderAccount],
                           previous: [AccountUsage], serial: Bool, userInitiated: Bool,
                           interval: TimeInterval, tick: Bool,
                           live: Set<String>? = nil,
                           hold: UsageReadHold = .shared,
                           now: Date = Date(), slowAfter: TimeInterval = slowProbeAfter,
                           onResult: (@Sendable (AccountUsage) async -> Void)? = nil) async -> [AccountUsage] {
        let previous = Dictionary(previous.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let minAge = minimumAge(interval: interval, tick: tick)
        let gated = gatedProviders.contains(provider.id)
        guard serial else {
            let due = active.filter { account in
                guard gated else { return true }
                return isDue(userInitiated: userInitiated, previous: previous[account.id], now: now,
                             minimumAge: minAge)
            }
            return await withTaskGroup(of: AccountUsage.self) { group in
                for account in due {
                    group.addTask { await timedFetch(provider, account, userInitiated: userInitiated) }
                }
                var results: [AccountUsage] = []
                for await usage in group {
                    await onResult?(usage)
                    results.append(usage)
                }
                return results
            }
        }
        let live = live ?? liveAccountIDs()
        let due = ordered(active, live: live).filter { account in
            guard !hold.holds(account.id, now: now, userInitiated: userInitiated) else { return false }
            // Just out of a 429 window: at least `coolingInterval`, whatever interval is chosen.
            let age = hold.cooling(account.id, now: now) ? max(minAge, coolingInterval) : minAge
            return isDue(userInitiated: userInitiated, previous: previous[account.id], now: now,
                         minimumAge: age)
        }
        return await lanes(provider, due, userInitiated: userInitiated, slowAfter: slowAfter,
                           onResult: onResult)
    }

    /// A probe still out after this long is slow: the next account starts beside it (B-1745).
    /// A normal read takes about 2 seconds.
    static let slowProbeAfter: TimeInterval = 10
    /// At most two probes at once, so one slow account never holds the rest while Claude still
    /// never runs many CLIs together (51c3a66d moved it to one at a time for that).
    static let maxLanes = 2

    private enum LaneEvent: Sendable { case done(Int, AccountUsage), slow(Int) }

    /// One account at a time; while every probe in flight is slow, one more starts, up to `maxLanes`.
    static func lanes(_ provider: any UsageProvider, _ due: [ProviderAccount], userInitiated: Bool,
                      slowAfter: TimeInterval,
                      onResult: (@Sendable (AccountUsage) async -> Void)?) async -> [AccountUsage] {
        await withTaskGroup(of: LaneEvent.self) { group in
            var next = 0, running: Set<Int> = [], slow: Set<Int> = [], results: [AccountUsage] = []
            func fill() {
                while next < due.count, running.count < maxLanes, running.isSubset(of: slow) {
                    let index = next, account = due[index]
                    next += 1
                    running.insert(index)
                    if running.count > 1 {
                        log.notice("probe second lane account=\(account.id, privacy: .public)")
                    }
                    group.addTask { .done(index, await timedFetch(provider, account, userInitiated: userInitiated)) }
                    group.addTask {
                        try? await Task.sleep(nanoseconds: UInt64(slowAfter * 1_000_000_000))
                        return .slow(index)
                    }
                }
            }
            fill()
            while !running.isEmpty, let event = await group.next() {
                switch event {
                case .slow(let index):
                    if running.contains(index) { slow.insert(index) }
                case .done(let index, let usage):
                    running.remove(index)
                    slow.remove(index)
                    await onResult?(usage)
                    results.append(usage)
                }
                fill()
            }
            group.cancelAll()  // the timers of probes that came back in time
            return results
        }
    }

    /// One provider's share of a round: which accounts, and whether one at a time (Claude).
    struct ProviderRound: Sendable {
        let provider: any UsageProvider
        let active: [ProviderAccount]
        let serial: Bool
    }

    /// Every provider's round at once (B-1745). Claude's accounts stay one at a time (two beside a
    /// slow one) inside their own round; what changed is that Codex no longer waits for the last of them, so a round lasts
    /// about as long as its slowest provider rather than the sum. Rows come back in provider order,
    /// each also handed to `onResult` the moment its probe returns.
    static func fetchRounds(_ rounds: [ProviderRound], previous: [AccountUsage], userInitiated: Bool,
                            interval: TimeInterval, tick: Bool,
                            live: Set<String>? = nil, now: Date = Date(),
                            onResult: (@Sendable (AccountUsage) async -> Void)? = nil) async -> [AccountUsage] {
        await withTaskGroup(of: (Int, [AccountUsage]).self) { group in
            for (index, round) in rounds.enumerated() {
                group.addTask {
                    (index, await fetchRound(round.provider, active: round.active, previous: previous,
                                             serial: round.serial, userInitiated: userInitiated,
                                             interval: interval, tick: tick, live: live, now: now, onResult: onResult))
                }
            }
            var byIndex: [Int: [AccountUsage]] = [:]
            for await (index, rows) in group { byIndex[index] = rows }
            return rounds.indices.flatMap { byIndex[$0] ?? [] }
        }
    }

    /// One probe, timed and logged.
    static func timedFetch(_ provider: any UsageProvider, _ account: ProviderAccount,
                           userInitiated: Bool) async -> AccountUsage {
        let start = Date()
        let usage = await provider.fetchUsage(for: account, userInitiated: userInitiated)
        let ms = Int(Date().timeIntervalSince(start) * 1000)
        let outcome = usage.error == nil ? "ok" : "error"
        log.notice("probe provider=\(provider.id, privacy: .public) account=\(account.id, privacy: .public) ms=\(ms, privacy: .public) outcome=\(outcome, privacy: .public)")
        return usage
    }

    /// One landed row swapped into what the panel shows, every other row untouched (B-1745): the
    /// same overlay and order the round's commit applies, so the commit lands on what is already there.
    static func landing(_ row: AccountUsage, into rows: [AccountUsage], fact: LiveRateFact?,
                        now: Date) -> [AccountUsage] {
        (rows.filter { $0.id != row.id } + [overlay(row, fact: fact, now: now)])
            .sorted { ($0.providerID, $0.accountLabel) < ($1.providerID, $1.accountLabel) }
    }

    // MARK: - A click is a forced read at most once a minute

    /// How close together two clicks may each force every Claude account to ask the endpoint.
    /// A forced read drops Claude Code's 60-second `/usage` snapshot, so every click was one more
    /// `GET /api/oauth/usage` per account. Seven clicks in 13 minutes on 2026-11-17, beside the reset
    /// inventory's own read of the same endpoint, ended in a 429 on Claude 2 that lasted an hour.
    static let clickFloor: TimeInterval = 60

    /// Whether a click now forces a full read. Inside the floor the click still runs a round, an
    /// ordinary one: accounts that landed a reading minutes ago are not asked again.
    static func clickForcesRead(lastForced: Date?, now: Date, floor: TimeInterval = clickFloor) -> Bool {
        guard let lastForced else { return true }
        return now.timeIntervalSince(lastForced) >= floor || now < lastForced
    }

    // MARK: - Holding off after a read Claude refused to fill

    /// An account whose `/usage` came back without its limits is left alone for a while. Seen
    /// 2026-11-17: the CLI's `GET /api/oauth/usage` got HTTP 429, printed only its header line and
    /// exited 0. The CLI's debug log names the server's wait ("429 remembered for this bearer; not
    /// asking again for 1184s"); measured twice 36 seconds apart it counted down (1184, 1148), so the
    /// server holds a fixed window and asking inside it only spends requests on the same bearer.
    ///
    /// With the server's wait known the hold lasts exactly that long and a manual refresh honours
    /// it too: the owner's refresh clicks every one to three minutes were what kept the account
    /// asking through the window. Without it the wait doubles per refusal in a row (5 to 30 minutes)
    /// and a manual refresh still reads. A landed read clears a ladder hold. Holds are kept in
    /// UserDefaults so an app restart inside the window does not ask again at once.
    ///
    /// AFTER A SERVER WINDOW the account stays at the idle pace for `coolDown` (2026-11-17: Claude 2
    /// came out of a 20-minute window at 02:38, went back to a read every 4 minutes beside its own
    /// sessions and the reset inventory, and at 03:06 the server answered with a 3588-second one).
    final class UsageReadHold: @unchecked Sendable {
        static let shared = UsageReadHold(defaults: .standard)
        static let firstWait: TimeInterval = 5 * 60
        static let longestWait: TimeInterval = 30 * 60
        /// Added to the server's wait so the next read lands after the window, not on its edge.
        static let margin: TimeInterval = 30
        /// How long after a server-stated window the account is read at the idle pace only.
        static let coolDown: TimeInterval = 60 * 60
        private static let key = "UsageReadHolds"

        private struct Hold { var until: Date; var wait: TimeInterval; var firm: Bool }
        private let lock = NSLock()
        private var holds: [String: Hold] = [:]
        private let defaults: UserDefaults?

        init(defaults: UserDefaults? = nil) {
            self.defaults = defaults
            // Only firm holds are stored; a stored one past its time is simply not loaded.
            let stored = defaults?.dictionary(forKey: Self.key) as? [String: Double] ?? [:]
            let now = Date()
            for (id, stamp) in stored where Date(timeIntervalSince1970: stamp) + Self.coolDown > now {
                holds[id] = Hold(until: Date(timeIntervalSince1970: stamp), wait: Self.firstWait, firm: true)
            }
        }

        /// Records a refusal and returns how long the account is left alone. `serverWait` is the
        /// wait the CLI reported for an HTTP 429, nil when it named none.
        @discardableResult
        func refused(_ accountID: String, now: Date, serverWait: TimeInterval? = nil) -> TimeInterval {
            lock.lock(); defer { lock.unlock() }
            let ladder = holds[accountID].map { min($0.wait * 2, Self.longestWait) } ?? Self.firstWait
            let wait: TimeInterval
            if let serverWait, serverWait > 0 {
                wait = serverWait + Self.margin
                holds[accountID] = Hold(until: now.addingTimeInterval(wait), wait: ladder, firm: true)
            } else {
                wait = ladder
                holds[accountID] = Hold(until: now.addingTimeInterval(wait), wait: ladder, firm: false)
            }
            persist()
            return wait
        }

        /// A landed read ends a ladder hold. A server-stated one stays until its cool-down is over.
        func landed(_ accountID: String) {
            lock.lock(); defer { lock.unlock() }
            guard let hold = holds[accountID], !hold.firm else { return }
            holds[accountID] = nil
            persist()
        }

        /// Out of a server-stated window but inside its cool-down.
        func cooling(_ accountID: String, now: Date) -> Bool {
            lock.lock(); defer { lock.unlock() }
            guard let hold = holds[accountID], hold.firm else { return false }
            return now >= hold.until && now < hold.until + Self.coolDown
        }

        /// Whether a round leaves the account alone. A manual refresh passes only a hold that has
        /// no server wait behind it.
        func holds(_ accountID: String, now: Date, userInitiated: Bool = false) -> Bool {
            lock.lock(); defer { lock.unlock() }
            guard let hold = holds[accountID], now < hold.until else { return false }
            return hold.firm || !userInitiated
        }

        /// When a server-stated hold ends, for the card's "retrying at" line.
        func firmUntil(_ accountID: String, now: Date) -> Date? {
            lock.lock(); defer { lock.unlock() }
            guard let hold = holds[accountID], hold.firm, now < hold.until else { return nil }
            return hold.until
        }

        private func persist() {
            guard let defaults else { return }
            let now = Date()
            let firm = holds.filter { $0.value.firm && $0.value.until + Self.coolDown > now }
                .mapValues { $0.until.timeIntervalSince1970 }
            defaults.set(firm, forKey: Self.key)
        }
    }

    // MARK: - The status-line channel (UsageBarCLI/LiveRates.swift)

    /// Lay the status line's numbers over a row's session and weekly windows when they moved after
    /// the row was read. The flagship window and `refreshedAt` are left alone: `refreshedAt` dates
    /// the probe, and the snapshot's readers (CapDetection) read it as that. Only Claude rows ever
    /// have a fact (the status line writes `claude:` ids), so the store passes every row through.
    ///
    /// A row that failed twice and is holding its last good numbers (`error` set by `foldLastGood`)
    /// is laid over like any other (B-3918): the status line is the fresher reading of those two
    /// windows. Its failure flags are left as they are, because the retry ladder and the flagship
    /// window, which the status line does not carry, still depend on them. A row that never loaded
    /// has no metrics, so there is nothing to lay over.
    static func overlay(_ row: AccountUsage, fact: LiveRateFact?, now: Date) -> AccountUsage {
        guard let fact, fact.accountID == row.id, fact.changedAt > row.refreshedAt else { return row }
        var copy = row
        copy.metrics = row.metrics.map { metric in
            let window: LiveRateWindow?
            switch metric.kind {
            case .session: window = fact.fiveHour
            case .weeklyAll: window = fact.sevenDay
            default: window = nil
            }
            guard let window, window.resetsAt > now,
                  (window.changedAt ?? fact.changedAt) > row.refreshedAt else { return metric }
            var updated = metric
            updated.usedPercent = window.usedPercent
            updated.severity = .fromUsedPercent(window.usedPercent)
            updated.resetsAt = window.resetsAt
            return updated
        }
        return copy
    }

    /// Live accounts first, so the accounts being spent are read earliest in a serial round;
    /// otherwise discovery order.
    static func ordered(_ accounts: [ProviderAccount], live: Set<String>) -> [ProviderAccount] {
        accounts.enumerated().sorted { a, b in
            let (la, lb) = (live.contains(a.element.id), live.contains(b.element.id))
            return la != lb ? la : a.offset < b.offset
        }.map(\.element)
    }
}

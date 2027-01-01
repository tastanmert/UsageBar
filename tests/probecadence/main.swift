import Foundation

// Assertion harness for which Claude accounts a background round probes (UsageBar/Core/ProbeCadence.swift)
// and for the store running those probes one at a time.

var passed = 0, failed = 0
func check(_ name: String, _ condition: Bool) {
    if condition { passed += 1; print("PASS \(name)") } else { failed += 1; print("FAIL \(name)") }
}

let now = Date(timeIntervalSince1970: 1_800_000_000)
func row(_ id: String = "claude:.claude3", readAgo: TimeInterval, resetsAt: Date? = nil) -> AccountUsage {
    let metric = UsageMetric(id: "session", kind: .session, label: "Session", modelName: nil,
                             usedPercent: 40, severity: .normal, resetsAt: resetsAt, isActive: false)
    return AccountUsage(id: id, providerID: "claude", accountLabel: "Claude 3",
                        planName: nil, accountEmail: nil, metrics: [metric],
                        refreshedAt: now.addingTimeInterval(-readAgo))
}
func due(userInitiated: Bool = false, _ previous: AccountUsage?,
         interval: TimeInterval = 15 * 60, tick: Bool = false) -> Bool {
    ProbeCadence.isDue(userInitiated: userInitiated, previous: previous, now: now,
                       minimumAge: ProbeCadence.minimumAge(interval: interval, tick: tick))
}

// MARK: - Cadence

check("A1 between ticks an account waits out the whole interval",
      !due(row(readAgo: 14 * 60)) && due(row(readAgo: 15 * 60)))
check("A2 the timer's round reads it whatever the interval, unless it was read moments ago",
      due(row(readAgo: 30), interval: 30 * 60, tick: true) && !due(row(readAgo: 10), interval: 2 * 60, tick: true))
check("A3b a refreshedAt in the future (clock set back) is due", due(row(readAgo: -60), interval: 30 * 60))
check("A4 a window that reset since the last read brings the read forward",
      due(row(readAgo: 5 * 60, resetsAt: now.addingTimeInterval(-60)), interval: 15 * 60))
check("A5 a reset that had already passed at the last read does not",
      !due(row(readAgo: 5 * 60, resetsAt: now.addingTimeInterval(-10 * 60)), interval: 15 * 60))
var failedRound = row(readAgo: 60); failedRound.lastRefreshFailed = true
var staleRow = row(readAgo: 60); staleRow.isStale = true
var errorRow = row(readAgo: 60); errorRow.error = "network down"
var emptyRow = row(readAgo: 60); emptyRow.metrics = []
check("A6 a failed, stale, errored or empty last read is retried",
      due(failedRound) && due(staleRow) && due(errorRow) && due(emptyRow))
check("A7 an account never read is read", due(nil))
check("A8 a manual refresh reads an account read just now",
      due(userInitiated: true, row(readAgo: 1)))

// MARK: - Live accounts

let dir = URL(fileURLWithPath: NSTemporaryDirectory())
    .appendingPathComponent("probecadence-\(UUID().uuidString)", isDirectory: true)
try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
try! "claude:.claude3\n".write(to: dir.appendingPathComponent("111.account"), atomically: true, encoding: .utf8)
try! "claude:.claude4".write(to: dir.appendingPathComponent("222.account"), atomically: true, encoding: .utf8)
try! "claude:.claude5".write(to: dir.appendingPathComponent("333.state"), atomically: true, encoding: .utf8)
let live = ProbeCadence.liveAccountIDs(dir: dir, isAlive: { $0 == 111 })
check("A9 only a live supervisor's .account file names a live account", live == ["claude:.claude3"])
try! "claude:.claude3".write(to: dir.appendingPathComponent("444.account"), atomically: true, encoding: .utf8)
check("liveSessionCounts counts two live sessions on one account",
      liveSessionCounts(dir: dir, isAlive: { [111, 222, 444].contains($0) })
          == ["claude:.claude3": 2, "claude:.claude4": 1])
// Unknown is nil, as the CLI's liveSessionCount reads it, and the badge reads nil as full.
let file111 = dir.appendingPathComponent("111.account")
chmod(file111.path, 0)
check("A9b a live supervisor's account file that cannot be read is unknown",
      liveSessionCounts(dir: dir, isAlive: { [111, 222].contains($0) }) == nil)
check("A9b …a dead supervisor's unreadable file is still skipped",
      liveSessionCounts(dir: dir, isAlive: { $0 == 222 }) == ["claude:.claude4": 1])
check("A9b …and liveAccountIDs keeps the accounts it could read, for probe order only",
      ProbeCadence.liveAccountIDs(dir: dir, isAlive: { [111, 222].contains($0) }) == ["claude:.claude4"])
chmod(file111.path, 0o644)
try! "".write(to: dir.appendingPathComponent("555.account"), atomically: true, encoding: .utf8)
check("A9b a live supervisor's empty account file is unknown",
      liveSessionCounts(dir: dir, isAlive: { $0 == 555 }) == nil)
chmod(dir.path, 0)
check("A9b a state directory that cannot be listed is unknown",
      liveSessionCounts(dir: dir, isAlive: { _ in true }) == nil)
chmod(dir.path, 0o755)
check("A9b a state directory nobody has written yet is a real zero",
      liveSessionCounts(dir: dir.appendingPathComponent("absent")) == [:])
try? FileManager.default.removeItem(at: dir)

func account(_ id: String) -> ProviderAccount {
    ProviderAccount(id: id, providerID: "claude", label: id, locator: [:])
}
check("A10 live accounts go first, the rest keep discovery order",
      ProbeCadence.ordered([account("a"), account("b"), account("c")], live: ["c"]).map(\.id)
          == ["c", "a", "b"])

// MARK: - What a round is asked to read (RefreshScope)

let since = now.addingTimeInterval(-30)
let click = RefreshScope(unlessReadSince: since)
check("S1 a click during a round leaves what that round just read alone, and reads the rest",
      !click.reads("a", previous: row(readAgo: 10)) && click.reads("a", previous: row(readAgo: 60))
          && click.reads("a", previous: nil))
check("S2 …but a reading that did not land is asked for again", {
    var failedNow = row(readAgo: 10); failedNow.lastRefreshFailed = true
    var erroredNow = row(readAgo: 10); erroredNow.error = "x"
    return click.reads("a", previous: failedNow) && click.reads("a", previous: erroredNow)
}())
let one = RefreshScope(accounts: ["a"]), other = RefreshScope(accounts: ["b"])
check("S3 a scoped request reads its account only, even one read a second ago",
      one.reads("a", previous: row(readAgo: 1)) && !one.reads("b", previous: nil))
check("S4 two scoped requests merge to both accounts", one.merged(with: other).accounts == ["a", "b"])
check("S5 anything merged with a full request is full",
      one.merged(with: .all) == .all && click.merged(with: .all) == .all && RefreshScope.all.merged(with: one) == .all)
check("S6 a click merged with a scoped request reads everything: neither limit covers the other",
      click.merged(with: one) == .all)
check("S7 two clicks keep the later moment",
      click.merged(with: RefreshScope(unlessReadSince: now)).unlessReadSince == now)

// MARK: - A provider that is down (ProviderOutage)

check("O1 the wait doubles from one minute and stops at eight",
      (0...6).map(ProviderOutage.wait(streak:)) == [0, 60, 120, 240, 480, 480, 480])
check("O2 every account failing holds the provider, one good reading does not", {
    var outage = ProviderOutage()
    outage.note("codex", read: 3, failed: 2, now: now)
    let partly = outage.holds("codex", now: now)
    outage.note("codex", read: 3, failed: 3, now: now)
    return !partly && outage.holds("codex", now: now.addingTimeInterval(30))
        && !outage.holds("codex", now: now.addingTimeInterval(56)) && !outage.holds("claude", now: now)
}())
check("O3 the second failure in a row waits two minutes, a success ends it, an empty round changes nothing", {
    var outage = ProviderOutage()
    outage.note("codex", read: 1, failed: 1, now: now)
    outage.note("codex", read: 1, failed: 1, now: now)
    outage.note("codex", read: 0, failed: 0, now: now)
    let held = outage.holds("codex", now: now.addingTimeInterval(110))
    outage.note("codex", read: 1, failed: 0, now: now)
    return held && !outage.holds("codex", now: now)
}())
do {
    let source = try! String(contentsOfFile: "UsageBar/Stores/UsageStore.swift", encoding: .utf8)
    check("O4 a clock's round needs an awake, online Mac and never lines up behind a running one",
          source.contains("if trigger?.isClock == true {")
              && source.contains("guard RefreshConditions.shared.allowsBackgroundReads || DemoUsage.isActive, !isRefreshing else { return }"))
    check("O5 the network or the lid coming back forgets every outage",
          source.contains("self?.outage = ProviderOutage()"))
}

// MARK: - One round

/// Records which accounts were fetched and how many fetches were in flight at once.
actor Probe {
    var inFlight = 0, peak = 0, ids: [String] = []
    func begin(_ id: String) { inFlight += 1; peak = max(peak, inFlight); ids.append(id) }
    func end() { inFlight -= 1 }
}
struct FakeProvider: UsageProvider {
    let id = "claude", displayName = "Fake"
    let probe: Probe
    func discoverAccounts() -> [ProviderAccount] { [] }
    func fetchUsage(for account: ProviderAccount, userInitiated: Bool) async -> AccountUsage {
        await probe.begin(account.id)
        try? await Task.sleep(nanoseconds: 30_000_000)
        await probe.end()
        return row(account.id, readAgo: 0)
    }
}
// a: read 10 seconds ago (not due). b: live, read 2 minutes ago (due). c: never read.
let roundAccounts = [account("a"), account("b"), account("c")]
let roundPrevious = [row("a", readAgo: 10), row("b", readAgo: 2 * 60)]

let serialProbe = Probe()
let serialRows = await ProbeCadence.fetchRound(FakeProvider(probe: serialProbe), active: roundAccounts,
                                               previous: roundPrevious, serial: true,
                                               userInitiated: false, interval: 2 * 60, tick: true, live: ["b"], now: now)
let serialIDs = await serialProbe.ids, serialPeak = await serialProbe.peak
check("A11 a Claude round reads only the due accounts, live first", serialIDs == ["b", "c"]
          && serialRows.map(\.id) == ["b", "c"])
check("A12 a Claude round runs one probe at a time", serialPeak == 1)

let manualProbe = Probe()
_ = await ProbeCadence.fetchRound(FakeProvider(probe: manualProbe), active: roundAccounts,
                                  previous: roundPrevious, serial: true,
                                  userInitiated: true, interval: 2 * 60, tick: true, live: ["b"], now: now)
let manualIDs = await manualProbe.ids
check("A12b a manual Claude round reads every account", manualIDs.sorted() == ["a", "b", "c"])

struct CodexProvider: UsageProvider {
    let id = "codex", displayName = "Codex"
    let probe: Probe
    func discoverAccounts() -> [ProviderAccount] { [] }
    func fetchUsage(for account: ProviderAccount, userInitiated: Bool) async -> AccountUsage {
        await FakeProvider(probe: probe).fetchUsage(for: account, userInitiated: userInitiated)
    }
}
let groupProbe = Probe()
let groupRows = await ProbeCadence.fetchRound(CodexProvider(probe: groupProbe), active: roundAccounts,
                                              previous: roundPrevious, serial: false,
                                              userInitiated: false, interval: 30 * 60, tick: true, live: [], now: now)
let groupPeak = await groupProbe.peak
check("A12c Codex still fetches every account at once in every round",
      groupRows.map(\.id).sorted() == ["a", "b", "c"] && groupPeak == 3)

// MARK: - A slow account does not hold the ones behind it (B-1745)

/// Per-account delays; records each start time, the peak in flight, and the order of starts and ends.
actor LaneLog {
    var inFlight = 0, peak = 0, events: [String] = [], startedAt: [String: Date] = [:], endedAt: [String: Date] = [:]
    func begin(_ id: String) { inFlight += 1; peak = max(peak, inFlight); events.append("start \(id)"); startedAt[id] = Date() }
    func end(_ id: String) { inFlight -= 1; events.append("end \(id)"); endedAt[id] = Date() }
}
struct LaneProvider: UsageProvider {
    let id = "claude", displayName = "Lanes"
    let delays: [String: Double]
    let log: LaneLog
    func discoverAccounts() -> [ProviderAccount] { [] }
    func fetchUsage(for account: ProviderAccount, userInitiated: Bool) async -> AccountUsage {
        await log.begin(account.id)
        try? await Task.sleep(nanoseconds: UInt64((delays[account.id] ?? 0.02) * 1_000_000_000))
        await log.end(account.id)
        return row(account.id, readAgo: 0)
    }
}
func laneRound(_ delays: [String: Double], slowAfter: TimeInterval = 0.15) async -> (LaneLog, [AccountUsage], Date) {
    let log = LaneLog(), start = Date()
    let rows = await ProbeCadence.fetchRound(LaneProvider(delays: delays, log: log),
                                             active: ["a", "b", "c", "d"].map(account), previous: [],
                                             serial: true, userInitiated: true, interval: 2 * 60, tick: true, live: [], now: now,
                                             slowAfter: slowAfter)
    return (log, rows, start)
}

let (calmLog, calmRows, calmStart) = await laneRound([:])
let calmPeak = await calmLog.peak, calmEvents = await calmLog.events
check("L1 with no slow account one probe runs at a time, in order",
      calmPeak == 1 && calmRows.map(\.id) == ["a", "b", "c", "d"]
          && calmEvents == ["start a", "end a", "start b", "end b", "start c", "end c", "start d", "end d"])
let defaultStart = Date()
_ = await ProbeCadence.fetchRound(LaneProvider(delays: [:], log: LaneLog()), active: ["a", "b"].map(account),
                                  previous: [], serial: true, userInitiated: true, interval: 2 * 60, tick: true, live: [], now: now)
check("L1 the slow timers of probes that came back in time do not hold the round open",
      Date().timeIntervalSince(defaultStart) < 2 && Date().timeIntervalSince(calmStart) < 3)

let (oneLog, oneRows, _) = await laneRound(["a": 1.2])
let onePeak = await oneLog.peak, oneStarts = await oneLog.startedAt, oneEnds = await oneLog.endedAt
check("L2 one stuck account: the next starts once it is slow, never more than two at once",
      onePeak == 2 && oneStarts["b"].map { $0.timeIntervalSince(oneStarts["a"]!) >= 0.14 } == true)
check("L2 …and every account behind it lands before the stuck one returns",
      ["b", "c", "d"].allSatisfy { (oneEnds[$0] ?? .distantFuture) < oneEnds["a"]! }
          && oneRows.map(\.id).last == "a" && oneRows.count == 4)

let (twoLog, _, _) = await laneRound(["a": 0.8, "b": 0.8])
let twoPeak = await twoLog.peak, twoStarts = await twoLog.startedAt, twoEnds = await twoLog.endedAt
check("L3 two stuck accounts: no third lane opens, the next waits for one of them",
      twoPeak == 2 && twoStarts["c"].map { $0 >= min(twoEnds["a"]!, twoEnds["b"]!) } == true)

// MARK: - Store wiring (read as text)

let store = (try? String(contentsOfFile: "UsageBar/Stores/UsageStore.swift", encoding: .utf8)) ?? ""
check("A12d the store routes every provider's round through the cadence at once, Claude serially",
      store.contains("ProbeCadence.fetchRounds(rounds, previous: accounts,")
          && store.contains("serial: provider.id == ClaudeAccounts.providerID")
          && !store.contains("group.addTask") && !store.contains("ProbeCadence.fetchRound("))
let launchLoop = store.components(separatedBy: "for account in active {").dropFirst().first ?? ""
check("A13 every enabled account still reaches the launchable homes, due or not",
      launchLoop.prefix(400).contains("launchHomes[account.id] = home"))


// MARK: - Rows land as their probes return (B-1745)

func labeled(_ id: String, _ provider: String, _ label: String, used: Double) -> AccountUsage {
    var usage = row(id, readAgo: 0)
    usage.providerID = provider; usage.accountLabel = label; usage.metrics[0].usedPercent = used
    return usage
}
let shown = [labeled("c1", "claude", "A", used: 10), labeled("c2", "claude", "B", used: 20),
             labeled("x1", "codex", "A", used: 30)]
let swapped = ProbeCadence.landing(labeled("c2", "claude", "B", used: 77), into: shown, fact: nil, now: now)
check("A16 a landed row replaces its own row and leaves every other row as it was",
      swapped.map(\.id) == ["c1", "c2", "x1"] && swapped[1].metrics[0].usedPercent == 77
          && swapped[0] == shown[0] && swapped[2] == shown[2])
let inserted = ProbeCadence.landing(labeled("c0", "claude", "0", used: 5), into: shown, fact: nil, now: now)
check("A16 a row not on screen yet is inserted in the panel's order",
      inserted.map(\.id) == ["c0", "c1", "c2", "x1"])
// B-2027: rows seeded from the last launch's cache are replaced in place as probes land: the count
// never drops to zero and never grows past the cached accounts, and only the landed row changes.
let reseeded = ProbeCadence.landing(labeled("x1", "codex", "A", used: 99), into: shown, fact: nil, now: now)
check("A16b a landing over seeded rows keeps every account and updates only its own row",
      reseeded.count == shown.count && reseeded[2].metrics[0].usedPercent == 99
          && reseeded[0] == shown[0] && reseeded[1] == shown[1])

/// Records when each fetch starts and ends and when each row reaches the callback.
actor Timeline {
    var events: [String] = []
    var inFlight: [String: Int] = [:], peak: [String: Int] = [:]
    func begin(_ provider: String) {
        inFlight[provider, default: 0] += 1; peak[provider] = max(peak[provider] ?? 0, inFlight[provider]!)
    }
    func end(_ provider: String, _ id: String) { inFlight[provider]! -= 1; events.append("end \(id)") }
    func landed(_ id: String) { events.append("land \(id)") }
}
struct TimedProvider: UsageProvider {
    let id: String, displayName = "Timed"
    let delay: UInt64
    let timeline: Timeline
    func discoverAccounts() -> [ProviderAccount] { [] }
    func fetchUsage(for account: ProviderAccount, userInitiated: Bool) async -> AccountUsage {
        await timeline.begin(id)
        try? await Task.sleep(nanoseconds: delay)
        await timeline.end(id, account.id)
        return labeled(account.id, id, account.id, used: 1)
    }
}
let timeline = Timeline()
let slow = TimedProvider(id: "claude", delay: 300_000_000, timeline: timeline)
let fast = TimedProvider(id: "codex", delay: 50_000_000, timeline: timeline)
let both = await ProbeCadence.fetchRounds(
    [.init(provider: slow, active: [account("s1"), account("s2")], serial: true),
     .init(provider: fast, active: [account("f1"), account("f2")], serial: false)],
    previous: [], userInitiated: true, interval: 2 * 60, tick: true, live: [], now: now,
    onResult: { await timeline.landed($0.id) })
let events = await timeline.events, peaks = await timeline.peak
let firstFastLand = events.firstIndex { $0 == "land f1" || $0 == "land f2" } ?? .max
let secondSlowEnd = events.firstIndex(of: "end s2") ?? -1
check("A17 the fast provider's rows land before the slow provider's second probe ends",
      firstFastLand < secondSlowEnd)
check("A17 Claude stays one probe at a time while the other provider runs beside it",
      peaks["claude"] == 1 && peaks["codex"] == 2)
check("A17 every row reaches the callback once and comes back in provider order",
      events.filter { $0.hasPrefix("land") }.count == 4
          && both.map(\.id).prefix(2) == ["s1", "s2"] && Set(both.map(\.id).suffix(2)) == ["f1", "f2"])

// The store's half, read as text: the store cannot be compiled into this harness.
let landRowBody = store.components(separatedBy: "private func landRow(").dropFirst().first?
    .components(separatedBy: "\n    }\n").first ?? ""
check("A18 the commit reuses a landed row rather than folding it a second time",
      store.contains("results.map { landedRows[$0.id] ?? applyLastGood($0) }")
          && landRowBody.components(separatedBy: "applyLastGood(usage)").count == 2
          && landRowBody.contains("removals.removedIDs(inRound: round)")
          && !landRowBody.contains("republishSnapshot"))
check("A19 a refresh asked for mid-round still queues exactly one follow-up",
      store.contains("private var refreshQueued = false")
          && store.components(separatedBy: "trigger: .queued").count == 2
          && store.contains("queuedUserInitiated = queuedUserInitiated || userInitiated"))
let cadence = (try? String(contentsOfFile: "UsageBar/Core/ProbeCadence.swift", encoding: .utf8)) ?? ""
let roundLog = (try? String(contentsOfFile: "UsageBar/Stores/UsageStore+RoundLog.swift", encoding: .utf8)) ?? ""
check("A20 the probe and round lines carry ids and timings, never an email",
      cadence.contains("probe provider=") && roundLog.contains("round trigger=")
          && !(cadence + roundLog).contains("accountEmail"))


// Refresh log records transitions and excludes provider text.
var refreshLog = RefreshFailureLog()
let logTime = Date(timeIntervalSince1970: 0)
check("refresh failure logs safe category only", refreshLog.transition(accountID: "claude:.claude2", error: "login failed private@example.com secret", failed: true, now: logTime) == "1970-01-01T00:00:00Z account=claude:.claude2 reason=authentication\n")
check("repeated failure stays quiet", refreshLog.transition(accountID: "claude:.claude2", error: "login failed private@example.com secret", failed: true, now: logTime) == nil)
check("changed reason logs", refreshLog.transition(accountID: "claude:.claude2", error: "network", failed: true, now: logTime)?.contains("reason=network") == true)
check("recovery logs once", refreshLog.transition(accountID: "claude:.claude2", error: nil, failed: false, now: logTime)?.contains("recovered") == true)
check("healthy refresh stays quiet", refreshLog.transition(accountID: "claude:.claude2", error: nil, failed: false, now: logTime) == nil)
let logRoot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
defer { try? FileManager.default.removeItem(at: logRoot) }
let logFile = logRoot.appendingPathComponent("refresh.log")
try RefreshFailureLog.append("one\n", to: logFile, limit: 5)
try RefreshFailureLog.append("two\n", to: logFile, limit: 5)
check("refresh log rotation preserves previous generation", try String(contentsOf: URL(fileURLWithPath: logFile.path + ".1"), encoding: .utf8) == "one\n")

// MARK: - Holding off after a read Claude refused to fill (429 spell, 2026-11-17)

let hold = ProbeCadence.UsageReadHold()
check("H1 a refused read holds the account for 5 minutes",
      hold.refused("b", now: now) == 5 * 60 && hold.holds("b", now: now.addingTimeInterval(4 * 60))
          && !hold.holds("b", now: now.addingTimeInterval(5 * 60)))
var waits: [TimeInterval] = []
for _ in 0..<4 { waits.append(hold.refused("b", now: now)) }
check("H2 refusals in a row double the wait up to 30 minutes", waits == [600, 1200, 1800, 1800])
hold.landed("b")
check("H3 a landed read clears the hold and the ladder",
      !hold.holds("b", now: now) && hold.refused("b", now: now) == 5 * 60)
check("H4 a hold on one account leaves the others alone", !hold.holds("c", now: now))

let heldProbe = Probe()
_ = await ProbeCadence.fetchRound(FakeProvider(probe: heldProbe), active: roundAccounts,
                                  previous: roundPrevious, serial: true, userInitiated: false,
                                  interval: 2 * 60, tick: true, live: ["b"], hold: hold, now: now)
let heldIDs = await heldProbe.ids
check("H5 a background round skips a held account, even a live one", heldIDs == ["c"])
let heldManualProbe = Probe()
_ = await ProbeCadence.fetchRound(FakeProvider(probe: heldManualProbe), active: roundAccounts,
                                  previous: roundPrevious, serial: true, userInitiated: true,
                                  interval: 2 * 60, tick: true, live: ["b"], hold: hold, now: now)
let heldManualIDs = await heldManualProbe.ids
check("H6 a manual refresh still reads an account held without a server wait", heldManualIDs.sorted() == ["a", "b", "c"])

let firm = ProbeCadence.UsageReadHold()
check("H8 a server-stated 429 wait holds for that wait plus the margin",
      firm.refused("b", now: now, serverWait: 1184) == 1184 + ProbeCadence.UsageReadHold.margin
          && firm.holds("b", now: now.addingTimeInterval(1200))
          && !firm.holds("b", now: now.addingTimeInterval(1184 + ProbeCadence.UsageReadHold.margin)))
let firmManualProbe = Probe()
_ = await ProbeCadence.fetchRound(FakeProvider(probe: firmManualProbe), active: roundAccounts,
                                  previous: roundPrevious, serial: true, userInitiated: true,
                                  interval: 2 * 60, tick: true, live: ["b"], hold: firm, now: now)
let firmManualIDs = await firmManualProbe.ids
check("H9 a manual refresh leaves an account inside a server-stated wait alone", firmManualIDs.sorted() == ["a", "c"])
check("H10 the card learns when the server-stated wait ends",
      firm.firmUntil("b", now: now) == now.addingTimeInterval(1184 + ProbeCadence.UsageReadHold.margin)
          && hold.firmUntil("b", now: now) == nil)
let suite = scratchSuite("probecadence-holds")
let holdStore = UserDefaults(suiteName: suite)!
ProbeCadence.UsageReadHold(defaults: holdStore).refused("b", now: Date(), serverWait: 600)
check("H11 a server-stated wait survives an app restart",
      ProbeCadence.UsageReadHold(defaults: holdStore).holds("b", now: Date(), userInitiated: true))
let restarted = ProbeCadence.UsageReadHold(defaults: holdStore)
restarted.landed("b")
check("H12 a landed read does not end a server-stated wait",
      ProbeCadence.UsageReadHold(defaults: holdStore).holds("b", now: Date()))
let cool = ProbeCadence.UsageReadHold()
cool.refused("b", now: now, serverWait: 600)
let windowEnd = now.addingTimeInterval(600 + ProbeCadence.UsageReadHold.margin)
check("H13 after the window the account cools down for an hour, then is free",
      !cool.cooling("b", now: now) && cool.cooling("b", now: windowEnd)
          && cool.cooling("b", now: windowEnd.addingTimeInterval(59 * 60))
          && !cool.cooling("b", now: windowEnd.addingTimeInterval(60 * 60)))
let coolProbe2 = Probe()
var coolPrev13 = [row("b", readAgo: 0)]
coolPrev13[0].refreshedAt = windowEnd.addingTimeInterval(-13 * 60)
_ = await ProbeCadence.fetchRound(FakeProvider(probe: coolProbe2), active: [account("b"), account("c")],
                                  previous: coolPrev13, serial: true, userInitiated: false,
                                  interval: 2 * 60, tick: true, live: ["b", "c"], hold: cool, now: windowEnd)
let coolAt13 = await coolProbe2.ids
let coolProbe15 = Probe()
var coolPrev15 = [row("b", readAgo: 0)]
coolPrev15[0].refreshedAt = windowEnd.addingTimeInterval(-15 * 60)
_ = await ProbeCadence.fetchRound(FakeProvider(probe: coolProbe15), active: [account("b")],
                                  previous: coolPrev15, serial: true, userInitiated: false,
                                  interval: 2 * 60, tick: true, live: ["b"], hold: cool, now: windowEnd)
let coolAt15 = await coolProbe15.ids
let coolProbe30Skip = Probe()
_ = await ProbeCadence.fetchRound(FakeProvider(probe: coolProbe30Skip), active: [account("b")],
                                  previous: coolPrev13, serial: true, userInitiated: false,
                                  interval: 30 * 60, tick: true, live: ["b"], hold: cool, now: windowEnd)
let coolAt30Skip = await coolProbe30Skip.ids
let coolProbe30Read = Probe()
_ = await ProbeCadence.fetchRound(FakeProvider(probe: coolProbe30Read), active: [account("b")],
                                  previous: coolPrev15, serial: true, userInitiated: false,
                                  interval: 30 * 60, tick: true, live: ["b"], hold: cool, now: windowEnd)
let coolAt30Read = await coolProbe30Read.ids
check("H14 a cooling account is read about every 15 min at most, whatever the interval",
      coolAt13 == ["c"] && coolAt15 == ["b"] && coolAt30Skip.isEmpty && coolAt30Read == ["b"])

// MARK: - Single cadence across all intervals and providers

struct NamedProvider: UsageProvider {
    let id: String
    let probe: Probe
    var displayName: String { id }
    func discoverAccounts() -> [ProviderAccount] { [] }
    func fetchUsage(for account: ProviderAccount, userInitiated: Bool) async -> AccountUsage {
        await FakeProvider(probe: probe).fetchUsage(for: account, userInitiated: userInitiated)
    }
}
func providerReads(_ provider: String, readAgo: TimeInterval, interval: TimeInterval,
                   tick: Bool = false, manual: Bool = false, failed: Bool = false) async -> [String] {
    let probe = Probe()
    var previous = row("a", readAgo: readAgo)
    previous.providerID = provider
    previous.lastRefreshFailed = failed
    let active = [ProviderAccount(id: "a", providerID: provider, label: "a", locator: [:]),
                  ProviderAccount(id: "b", providerID: provider, label: "b", locator: [:])]
    _ = await ProbeCadence.fetchRound(NamedProvider(id: provider, probe: probe), active: active,
                                      previous: [previous], serial: provider == "claude",
                                      userInitiated: manual, interval: interval, tick: tick, live: [], now: now)
    return await probe.ids.sorted()
}
// Every provider reads on the next tick, even when the last read took 90 seconds to finish.
var allIntervalsRead = true
for minutes in [2, 5, 15, 30] {
    let interval = TimeInterval(minutes * 60)
    let readAgo = interval - 90
    for provider in ["claude", "codex", "gemini", "elevenlabs"] {
        let ids = await providerReads(provider, readAgo: readAgo, interval: interval, tick: true)
        if ids != ["a", "b"] { allIntervalsRead = false }
    }
}
check("P1 every provider reads on the next tick across 2, 5, 15 and 30 min intervals", allIntervalsRead)

// Retry round 62 s after a read: skips Claude/Gemini/ElevenLabs, reads Codex and any failed one.
var retrySkips = true
for provider in ["claude", "gemini", "elevenlabs"] {
    let ok = await providerReads(provider, readAgo: 62, interval: 2 * 60)
    let retried = await providerReads(provider, readAgo: 62, interval: 2 * 60, failed: true)
    let clicked = await providerReads(provider, readAgo: 62, interval: 2 * 60, manual: true)
    if ok != ["b"] || retried != ["a", "b"] || clicked != ["a", "b"] { retrySkips = false }
}
let codexAt30s = await providerReads("codex", readAgo: 30, interval: 30 * 60)
check("P2 a retry round a minute after a read skips Claude/Gemini/ElevenLabs but reads failed, manual and Codex",
      retrySkips && codexAt30s == ["a", "b"])

UserDefaults.standard.removePersistentDomain(forName: suite)
check("C1 the first click forces a full read", ProbeCadence.clickForcesRead(lastForced: nil, now: now))
check("C2 a click within a minute of a forced one runs an ordinary round",
      !ProbeCadence.clickForcesRead(lastForced: now, now: now.addingTimeInterval(59)))
check("C3 a click a minute later forces a read again",
      ProbeCadence.clickForcesRead(lastForced: now, now: now.addingTimeInterval(60)))
check("C4 a clock set back does not lock clicks out",
      ProbeCadence.clickForcesRead(lastForced: now, now: now.addingTimeInterval(-5)))
var limitLog = RefreshFailureLog()
check("H7 the limiting message is logged as rate-limited, not as a login problem",
      limitLog.transition(accountID: "claude:.claude", error: "Claude is limiting usage reads: showing the last reading",
                                     failed: true, now: logTime)?.contains("reason=rate-limited") == true)

print(failed == 0 ? "ALL \(passed) PASS" : "\(failed) FAILED")
exit(failed == 0 ? 0 : 1)

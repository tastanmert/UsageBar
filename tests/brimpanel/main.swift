import Foundation

// UsageBar panel model: UsageBar snapshot -> rows, tightest, thresholds, resets, glyph, layout, Turkish formats.
var failures = 0
func check(_ ok: Bool, _ what: String) {
    if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what)") }
}

let now = BrimFixtures.now
let utc = BrimPanelModel.Format(timeZone: TimeZone(identifier: "UTC")!)
func model(_ snapshot: UsageSnapshot?, failed: Bool = false, loaded: Bool = true,
           claudeResets: [String: BrimPanelModel.ClaudeResets] = [:]) -> BrimPanelModel {
    BrimPanelModel.make(snapshot: snapshot, readFailed: failed, loaded: loaded, now: now,
                        claudeResets: claudeResets, format: utc)
}
func row(_ m: BrimPanelModel, _ name: String) -> BrimPanelModel.Row? {
    m.groups.flatMap(\.rows).first { $0.name == name }
}

var zeroRow = row(model(BrimFixtures.normal()), "Backoffice")!
check(zeroRow.hasNoResetCredits, "known zero credits")
zeroRow.resetCredits = nil
check(!zeroRow.hasNoResetCredits, "unknown credits are not zero")
zeroRow.resetCredits = .init(id: zeroRow.id, count: 0, expires: nil, expiryUnknown: false, heldOver: true)
check(!zeroRow.hasNoResetCredits, "failed read of previous zero is unknown")

let usedCell = BrimPanelModel.cell(9).displayed(used: true)
check(usedCell.percentText == "91%" && usedCell.fill == 0.91 && usedCell.level == .critical,
      "used percentage and fill preserve remaining severity")
check(usedCell.displayed(used: false).percentText == "9%", "display conversion is reversible")
check(BrimPanelModel.cell(nil).displayed(used: true).remaining == nil, "missing data stays missing")
print("thresholds")
check(BrimPanelModel.level(31) == .plenty && BrimPanelModel.level(30) == .low
          && BrimPanelModel.level(10) == .low && BrimPanelModel.level(9.5) == .critical
          && BrimPanelModel.level(0) == .limit, ">30 plenty, 10-30 low, <10 critical, 0 limit")

print("normal fleet")
let normal = model(BrimFixtures.normal())
check(normal.updated == "14:13" && normal.banner == nil && !normal.dimmed && normal.body == .accounts,
      "fresh snapshot: updated time, no banner, not dimmed")
check(normal.groups.map(\.id) == ["claude", "codex"], "Claude group, then Codex")
check(normal.groups.map { $0.rows.count } == [3, 2], "three and two accounts")
let main = row(normal, "Main")!
check(main.fiveHour.percentText == "62%" && main.fiveHour.level == .plenty && main.fiveHour.fill == 0.62,
      "5h cell shows remaining with the bar filled to it")
check(main.fiveHourReset == .init(relative: "2h 14m", withinDay: true, clock: "16:28", minutes: 134),
      "5h reset relative + clock, and its minutes for the notch")
check(main.weeklyReset?.withinDay == false && main.label == "Main" && main.home == nil, "weekly beyond a day; unique label has no home")
check(main.weeklyReset?.clock.hasPrefix("Thu") == true || main.weeklyReset?.clock.contains(" ") == true,
      "a reset beyond a day carries its weekday (\(main.weeklyReset?.clock ?? "nil"))")
check(main.model?.name == "Fable" && main.model?.cell.percentText == "28%", "model window line")
check(main.resetCredits == nil, "Claude: no reset data, so no count")
check(row(normal, "Work")!.fiveHour.level == .critical && row(normal, "Work")!.fiveHourReset?.relative == "47m",
      "Work 9% is critical")
check(row(normal, "Spare")!.isBest && !main.isBest, "best Claude is Spare (most headroom)")
check(row(normal, "Info")!.isBest, "best Codex is Info")
let backoffice = row(normal, "Backoffice")!
check(backoffice.fiveHour.level == .limit && backoffice.fiveHour.percentText == "0%" && backoffice.headroom == 0,
      "Backoffice at its 5h limit is a limit cell (the view says Limit)")
check(row(normal, "Info")!.resetCredits?.count == 2 && row(normal, "Info")!.resetCredits?.expires == "12 Dec",
      "Codex reset bank: count and expiry")
check(backoffice.resetCredits?.count == 0, "a reported empty bank is zero, not missing")
check(normal.tightest?.accountName == "Backoffice" && normal.tightest?.window == .fiveHour
          && normal.tightest?.remaining == 0 && normal.tightest?.level == .limit,
      "tightest: the window with least left anywhere")
check(normal.glyph == .init(kind: .normal, fill: 0.73, dashed: false, text: "73%",
                           fiveHourFill: 0.94, weeklyFill: 0.73),
      "glyph: best account's headroom (\(normal.glyph))")

print("one account at its limit, the rest fine")
let oneLimit = model(BrimFixtures.normal(backofficeFive: 0))
check(oneLimit.glyph.kind == .normal && oneLimit.tightest?.level == .limit, "one wall does not empty the mark")

print("every account limited")
let limited = model(BrimFixtures.allLimited)
check(limited.glyph.kind == .allLimited && limited.glyph.fill == 0,
      "empty mark when no account has headroom")
check(limited.glyph.text == "1:32", "countdown to the earliest account that opens (\(limited.glyph.text ?? "nil"))")
check(limited.groups.allSatisfy { group in group.rows.allSatisfy { !$0.isBest } }, "no best pick among walls")

print("stale snapshot")
let stale = model(BrimFixtures.normal(generatedMinutesAgo: 14))
let offlineModel = BrimPanelModel.make(snapshot: BrimFixtures.normal(generatedMinutesAgo: 14), readFailed: false, loaded: true, now: now, offline: true)
if case .offline(let last?) = offlineModel.banner {
    check(!last.isEmpty && offlineModel.dimmed && offlineModel.groups.flatMap(\.rows).allSatisfy { !$0.refreshFailed },
          "offline: one notice with the last reading's time, no failure on any card")
} else { check(false, "offline: one notice with the last reading's time, no failure on any card") }
check(BrimPanelModel.make(snapshot: nil, readFailed: false, loaded: false, now: now, offline: true).banner == .offline(last: nil),
      "offline before the first reading says so without a time")
check([1, 2, 5, 15].map { BrimPanelModel.staleAfter(refreshMinutes: $0) / 60 } == [10, 10, 11, 31],
      "old data is two missed rounds of the chosen interval, never under ten minutes")
check(stale.banner == .stale(minutes: 14) && stale.dimmed && stale.glyph.dashed && stale.glyph.text == "73%",
      "stale: banner with age, dimmed, dashed glyph keeps the last value")
check(model(BrimFixtures.normal(generatedMinutesAgo: 9)).banner == nil, "nine minutes is still fresh")

print("unreadable snapshot")
let unreadable = model(nil, failed: true)
check(unreadable.banner == .unavailable && unreadable.body == .noData && unreadable.groups.isEmpty,
      "never read: error banner, no rows")
check(unreadable.glyph == .init(kind: .empty, fill: 0, dashed: true, text: nil), "glyph: dashed, no number")
let lastGood = model(BrimFixtures.normal(), failed: true)
check(lastGood.banner == .unavailable && lastGood.dimmed && lastGood.groups.count == 2,
      "read failed after a good read: last values kept, dimmed")
let loading = model(nil, loaded: false)
check(loading.body == .loading && loading.banner == nil, "before the first read: loading, no error")

print("reset data present / absent")
let usageBarShape = model(BrimFixtures.noFiveHourCodex)
let codexGroup = usageBarShape.groups.first { $0.id == "codex" }!
check(codexGroup.rows.map(\.name) == ["Codex 100 (.codex)", "Codex 100 (.codex2)"], "duplicate labels get their home")
check(codexGroup.rows.map(\.label) == ["Codex 100", "Codex 100"] && codexGroup.rows.map(\.home) == [".codex", ".codex2"],
      "…and the row keeps label and home apart")
check(codexGroup.rows.allSatisfy { $0.fiveHour.remaining == nil && $0.fiveHour.percentText == "—" && $0.fiveHourReset == nil },
      "no 5h reading is a dash, never 0%")
check(codexGroup.weeklyOnly && !usageBarShape.groups[0].weeklyOnly,
      "Codex with no 5h anywhere is a weekly-only group; Claude is not")
check(codexGroup.rows.allSatisfy { $0.resetWindow == .weekly && $0.reset != nil && $0.reset == $0.weeklyReset },
      "no 5h window: the reset column shows the weekly reset")
check(codexGroup.rows[0].reset == .init(relative: "1d 22h", withinDay: false, clock: "Mon 12:54", minutes: 2800),
      "weekly reset beyond a day: relative on top, weekday clock below (\(String(describing: codexGroup.rows[0].reset)))")
check(usageBarShape.groups[0].rows[0].resetWindow == .fiveHour, "an account with a 5h window keeps the 5h reset column")
check(normal.groups.allSatisfy { !$0.weeklyOnly } && main.resetWindow == .fiveHour && main.reset == main.fiveHourReset,
      "fleet with 5h windows: 5h reset column, not weekly-only")
let mixed = model(BrimFixtures.snapshot([
    BrimFixtures.codex(".codex", "A", plan: "Pro", five: 50, fiveIn: 60, weekly: 40, weeklyIn: 3000, credits: nil),
    BrimFixtures.codex(".codex2", "B", plan: "Pro", weekly: 30, weeklyIn: 4000, credits: nil),
]))
check(!mixed.groups[0].weeklyOnly && row(mixed, "B")?.resetWindow == .weekly && row(mixed, "A")?.resetWindow == .fiveHour,
      "mixed group: per-row reset window, group keeps its 5h column")
check(usageBarShape.groups[0].rows[0].resetCredits == nil, "Claude row: no reset button data")
check(usageBarShape.tightest?.window == .weekly && usageBarShape.tightest?.remaining == 5
          && usageBarShape.tightest?.accountName == "Codex 100 (.codex2)",
      "tightest tie on 5% goes to the window that stays shut longer")
check(usageBarShape.glyph.text == "35%", "glyph caps a full 5h by the weekly behind it")
let noResets = model(BrimFixtures.noResetData)
check(noResets.groups.flatMap(\.rows).allSatisfy { $0.resetCredits == nil },
      "no reset data anywhere: no reset data on any row")


print("model window column and Claude resets")
check(normal.groups[0].modelColumn == "Fable" && normal.groups[1].modelColumn == nil,
      "Claude group gets a Fable column, Codex none")
check(row(normal, "Work")!.model == nil && main.model?.cell.percentText == "28%",
      "an account without the window has an empty cell")
let withResets = model(BrimFixtures.normal(), claudeResets: BrimFixtures.claudeResets)
let mainResets = row(withResets, "Main")!.resetCredits
check(mainResets?.count == 2 && mainResets?.lines.map(\.kind) == [.full, .fable]
          && mainResets?.lines.map(\.expires) == ["10 Dec", "9 Mar"],
      "Claude: full and Fable listed apart with their expiry")
check(row(withResets, "Work")!.resetCredits?.count == 0 && row(withResets, "Work")!.resetUnknown == nil,
      "Claude: the server said 0, so 0")
check(row(withResets, "Spare")!.resetCredits == nil && row(withResets, "Spare")!.resetUnknown == .loginExpiring,
      "Claude: unknown is not 0 (no count, a reason)")
check(row(withResets, "Info")!.resetCredits?.lines.map(\.kind) == [.codex, .codex], "Codex: one line per reset credit")
check(row(normal, "Main")!.resetCredits == nil && row(normal, "Main")!.resetUnknown == nil,
      "without UsageBar's read, Claude rows show no reset data")
let mixedModels = model(BrimFixtures.snapshot([
    BrimFixtures.claude(".claude", "A", plan: "Max", five: 50, fiveIn: 60, weekly: 40, weeklyIn: 3000, fable: 30, fableIn: 3000),
    BrimFixtures.claude(".claude2", "B", plan: "Max", five: 50, fiveIn: 60, weekly: 40, weeklyIn: 3000, fable: 20,
                        fableIn: 3000, modelName: "Opus"),
]))
check(mixedModels.groups[0].modelColumn == "Model", "two different model windows share a Model column")

print("zero accounts")
let empty = model(BrimFixtures.empty)
check(empty.body == .noAccounts && empty.groups.isEmpty && empty.tightest == nil,
      "valid empty snapshot: empty state, no tightest")
check(empty.glyph == .init(kind: .empty, fill: 0, dashed: false, text: nil), "glyph: outline only, no 0%")

print("formatting")
check(utc.duration(until: now.addingTimeInterval(47 * 60), now: now) == "47m", "under an hour: 47m")
check(utc.duration(until: now.addingTimeInterval(134 * 60), now: now) == "2h 14m", "2h 14m")
check(utc.duration(until: now.addingTimeInterval(-60), now: now) == nil, "a passed reset has no countdown")
check(utc.duration(until: now.addingTimeInterval(47 * 3600), now: now) == "1d 23h", "beyond a day: 1d 23h")
check(utc.countdown(now.addingTimeInterval(92 * 60), now: now) == "1:32", "menu bar countdown h:mm")

print("Turkish formats")
let tr = BrimPanelModel.Format(timeZone: TimeZone(identifier: "UTC")!, locale: Locale(identifier: "tr"))
check(tr.duration(until: now.addingTimeInterval((3 * 60 + 47) * 60), now: now) == "3 sa 47 dk", "3 sa 47 dk")
check(tr.duration(until: now.addingTimeInterval(47 * 60), now: now) == "47 dk", "47 dk")
check(tr.duration(until: now.addingTimeInterval(47 * 3600), now: now) == "1 g 23 sa", "1 g 23 sa")
check(tr.duration(until: now.addingTimeInterval(48 * 3600), now: now) == "2 g", "whole days: 2 g")
check(tr.countdown(now.addingTimeInterval(52 * 3600), now: now) == "2 g 4 sa", "menu bar countdown beyond a day: 2 g 4 sa")
check(tr.countdown(now.addingTimeInterval(92 * 60), now: now) == "1:32", "menu bar countdown h:mm stays")
// 2026-11-14 is a Saturday; 2026-11-18 a Wednesday.
let wednesday = now.addingTimeInterval(4 * 86400 - (14 * 60 + 14) * 60 + (12 * 60 + 9) * 60)
check(tr.clock(wednesday, now: now) == "Çar 12:09", "Turkish weekday, 24-hour clock: \(tr.clock(wednesday, now: now))")
check(utc.clock(wednesday, now: now) == "Wed 12:09", "English default keeps Wed 12:09")
let weekdays = (0..<7).map { tr.clock(now.addingTimeInterval(Double($0 + 1) * 86400), now: now).split(separator: " ")[0] }
check(Set(weekdays) == ["Paz", "Pzt", "Sal", "Çar", "Per", "Cum", "Cmt"], "Turkish weekday abbreviations: \(weekdays)")
check(tr.clock(now.addingTimeInterval(9 * 3600), now: now) == "23:14", "evening is 23:14, never 11:14 PM")
check(tr.day(ISO8601DateFormatter().date(from: "2026-12-10T22:00:00Z")!) == "10 Ara", "Turkish month: 10 Ara")
check(tr.span(until: now.addingTimeInterval(28 * 86400 + 7200), now: now) == "28 g", "credit end in whole days: 28 g")
check(utc.span(until: now.addingTimeInterval(3 * 3600), now: now) == "3h", "under a day the span keeps hours")
check(tr.span(until: now.addingTimeInterval(-1), now: now) == nil, "a lapsed credit has no span")
let trModel = BrimPanelModel.make(snapshot: BrimFixtures.normal(), readFailed: false, loaded: true, now: now,
                                  claudeResets: BrimFixtures.claudeResets, format: tr)
let trRows = trModel.groups.flatMap(\.rows)
let trTexts = trRows.flatMap { [$0.fiveHourReset, $0.weeklyReset, $0.reset].compactMap { $0 }.flatMap { [$0.relative ?? "", $0.clock] } }
check(!trTexts.contains { $0.range(of: #"\d[hmd]\b|Mon|Tue|Wed|Thu|Fri|Sat|Sun|AM|PM"#, options: .regularExpression) != nil },
      "no English unit or weekday left in Turkish reset times: \(trTexts)")

print("reset line")
let english = BrimPanelText(localize: { $0 })
let turkishWords: [String: String] = [
    "Reset credit": "Sıfırlama hakkı", "Full reset": "Tam sıfırlama", "Fable reset": "Fable sıfırlama",
    "1 reset left": "1 sıfırlama hakkı", "%d resets left": "%d sıfırlama hakkı",
    "expires in %@": "%@ sonra sona erer", "%d full": "%d tam", "%d Fable": "%d Fable",
    "Resets in %@": "%@ sonra sıfırlanır", "Reset due": "Sıfırlanma bekleniyor", "5 hours": "5 saat", "Weekly": "Haftalık",
]
let turkishText = BrimPanelText(localize: { turkishWords[$0] ?? $0 })
let trInfo = trRows.first { $0.name == "Info" }!
check(turkishText.resetSummary(trInfo.resetCredits) == "Sıfırlama hakkı · 28 g sonra sona erer\nSıfırlama hakkı",
      "Codex: one plain line with the expiry (\(turkishText.resetSummary(trInfo.resetCredits) ?? "nil"))")
check(english.resetSummary(row(withResets, "Info")!.resetCredits) == "Reset credit · expires in 28d\nReset credit", "English Codex line")
let oneCodex = model(BrimFixtures.noFiveHourCodex)
check(english.resetSummary(oneCodex.groups[1].rows[0].resetCredits)?.hasPrefix("Reset credit · expires in ") == true,
      "singular: 1 reset left")
let trMain = trRows.first { $0.name == "Main" }!
check(turkishText.resetSummary(trMain.resetCredits) == "Tam sıfırlama · 26 g sonra sona erer\nFable sıfırlama · 114 g sonra sona erer",
      "Claude: full and Fable on one line, the soonest end (\(turkishText.resetSummary(trMain.resetCredits) ?? "nil"))")
check(turkishText.resetSummary(trRows.first { $0.name == "Work" }!.resetCredits) == nil, "no reset left: no line")
check(turkishText.resetSummary(trRows.first { $0.name == "Spare" }!.resetCredits) == nil
          && trRows.first { $0.name == "Spare" }!.resetUnknown == .loginExpiring,
      "unknown: no line in the panel, the reason stays on the row for Settings")
check(turkishText.resetSummary(trRows.first { $0.name == "Backoffice" }!.resetCredits) == nil, "Codex bank at 0: no line")
check(turkishText.resetSummary(row(normal, "Main")!.resetCredits) == nil, "no Claude read: no line")
let fableOnly = BrimPanelModel.ResetCredit(id: "x", count: 1, lines: [.init(kind: .fable, count: 1, expires: nil)],
                                           expires: nil, expiryUnknown: true)
check(turkishText.resetSummary(fableOnly) == "Fable sıfırlama", "Fable only, undated: the count alone")
check(english.accountStatus(trRows.first { $0.name == "Spare" }!) == "Session needs renewing"
          && english.accountStatus(trRows.first { $0.name == "Work" }!) == "No reset credits"
          && english.accountStatus(trInfo) == "2 left",
      "Settings > Accounts says where each account stands")
check(turkishText.resetsIn(trMain.fiveHourReset!) == "2 sa 14 dk sonra sıfırlanır", "detailed: 2 sa 14 dk sonra sıfırlanır")
check(turkishText.resetsIn(.init(relative: nil, withinDay: true, clock: "09:00")) == "Sıfırlanma bekleniyor",
      "a passed reset says it is due")
check(turkishText.window(.fiveHour) == "5 saat" && turkishText.window(.weekly) == "Haftalık"
          && turkishText.window(.model("Fable")) == "Fable", "window labels: 5 saat, Haftalık, Fable")

print("removed from the panel")
let panelFields = Mirror(reflecting: normal).children.compactMap(\.label)
let groupFields = Mirror(reflecting: normal.groups[0]).children.compactMap(\.label)
check(!panelFields.contains("resetTotal") && !groupFields.contains { ["poolLeft", "poolKnownCount", "nextFiveHourReset"].contains($0) },
      "no pool, no reset total, no next-reset summary: \(groupFields)")
check(normal.groups.allSatisfy { $0.rows.filter(\.isBest).count <= 1 }, "at most one marked account per provider")

print("layout")
func cards(_ list: [(String, CGFloat)]) -> [BrimCardPacking.Card] { list.map { .init(provider: $0.0, height: $0.1) } }
/// Heights the columns end at once each short one is stretched.
func ends(_ p: BrimCardPacking, _ c: [BrimCardPacking.Card]) -> [CGFloat] {
    p.columns.map { $0.reduce(0) { $0 + c[$1].height } + BrimCardPacking.gap * CGFloat($0.count - 1) }
}
let mine = cards([("claude", 126), ("codex", 84), ("codex", 106), ("codex", 84), ("gemini", 228)])
let packed = BrimCardPacking.best(mine, screenWidth: 1800, room: 900)
check(packed.columns == [[0, 4], [1, 2, 3]],
      "one Claude, three Codex, one Gemini: two columns, the three Codex one under another (\(packed.columns))")
check(packed.panelWidth <= 644 && packed.height <= 430 && packed.stretch < 25, "and it is short and even (\(packed.height), stretch \(packed.stretch))")
let uneven = cards([("claude", 126), ("codex", 165), ("codex", 124), ("codex", 105), ("gemini", 228)])
check(BrimCardPacking.best(uneven).columns == [[0, 4], [1, 2, 3]], "also where another split is a card shorter")
let six = cards([("claude", 146), ("codex", 84), ("codex", 104), ("codex", 84), ("gemini", 247), ("elevenlabs", 104)])
let sixPacked = BrimCardPacking.best(six, screenWidth: 1512, room: 850)
check(sixPacked.columns == [[0, 4], [1, 2, 3, 5]], "with ElevenLabs: Codex keep their column (\(sixPacked.columns))")
let lopsided = cards([("claude", 148)] + Array(repeating: ("codex", 148), count: 8))
check(BrimCardPacking.best(lopsided, screenWidth: 1512, room: 850).height <= 760, "eight of one provider do not make one long column")
for claudes in [4, 5] {
    let many = cards((0..<11).map { ($0 < claudes ? "claude" : $0 < 8 ? "codex" : "gemini", 120) })
    let p = BrimCardPacking.pack(many, columns: 3)
    let seats = p.columns.map { Set($0.map { many[$0].provider }).count }
    check(seats == [1, 1, 1], "past nine cards the providers still stand together (\(p.columns))")
}

print("the user's own arrangement")
let ids = ["a", "b", "c", "d", "e"]
func placed(_ saved: [[String]], ids: [String] = ids, width: CGFloat? = 1512, keepsEmpty: Bool = false) -> [[Int]] {
    BrimCardPacking.placed(Array(mine.prefix(ids.count)), ids: ids, in: saved, screenWidth: width, keepsEmpty: keepsEmpty).columns
}
check(placed([["e", "a"], ["d", "b", "c"]]) == [[4, 0], [3, 1, 2]], "the cards stand where they were put, also out of order")
check(placed([["a"], ["b"], ["c", "d", "e"]]) == [[0], [1], [2, 3, 4]], "in as many columns as the user chose")
check(placed([["gone"], ["e", "a", "x"], ["d", "b", "c"]]) == [[4, 0], [3, 1, 2]], "an account that is gone leaves no hole and no column")
check(placed([["a", "e"], ["b", "c"]]) == [[0, 4], [1, 2, 3]], "a new account stands under the last of its provider")
check(placed([["a"], ["b", "c", "d"]]) == [[0, 4], [1, 2, 3]], "the first of a provider goes to the shortest column")
check(placed([["a", "a"], ["b", "a", "c", "d", "e"]]) == [[0], [1, 2, 3, 4]], "a card named twice is there once")
check(placed([["a"], ["b"], ["c"], ["d", "e"]], width: 700) == [[0], [1, 2, 3, 4]], "a narrow screen folds the columns that do not fit")
check(placed([["x"], []]) == BrimCardPacking.best(mine, screenWidth: 1512).columns, "nothing known in it: the panel arranges the cards")
check(placed([[], ["a", "b", "c", "d", "e"]], keepsEmpty: true) == [[], [0, 1, 2, 3, 4]], "the column a dragged card left stays open")
let own = BrimCardPacking.placed(mine, ids: ids, in: [["a"], ["b", "c", "d", "e"]], screenWidth: 1512)
check(own.growth(30) == 30 && own.growth(200) == 0, "a card is not blown up to fill a column the user left short")
let auto = BrimCardPacking.best(mine, screenWidth: 1512)
check(auto.growth(auto.stretch) == auto.stretch && auto.growth(-1) == 0, "the panel's own arrangement still ends on one line")
check(BrimCardPacking.mostColumns(6, screenWidth: 1512) == 4 && BrimCardPacking.mostColumns(3) == 3
          && BrimCardPacking.mostColumns(6, screenWidth: 700) == 2 && BrimCardPacking.mostColumns(1, screenWidth: 200) == 1,
      "as many columns to choose as there are cards and room for")

let board = [["a", "b"], ["c", "d", "e"]]
let middles: [String: CGFloat] = ["a": 50, "b": 150, "c": 40, "d": 120, "e": 200]
func drop(_ id: String, _ x: CGFloat, _ y: CGFloat) -> [[String]] {
    BrimCardPacking.dropping(id, at: CGPoint(x: x, y: y), in: board, middles: middles)
}
check(drop("a", 400, 100) == [["b"], ["c", "a", "d", "e"]], "dropped between two cards of the other column")
check(drop("a", 400, 5) == [["b"], ["a", "c", "d", "e"]] && drop("a", 400, 900) == [["b"], ["c", "d", "e", "a"]], "above the first, below the last")
check(drop("e", 100, 100) == [["a", "e", "b"], ["c", "d"]], "and back to the left")
check(drop("a", 100, 40) == board && drop("a", 100, 160) == [["b", "a"], ["c", "d", "e"]], "in its own column: past the middle of the next card")
check(drop("a", -80, 10) == board && drop("a", 5000, 10) == [["b"], ["a", "c", "d", "e"]], "outside the panel: the nearest column")
check(drop("zz", 10, 10) == board, "an unknown card changes nothing")
check(BrimCardPacking.dropping("a", at: CGPoint(x: 10, y: 10), in: [["a"], ["b"]], middles: [:]) == [["a"], ["b"]]
          && BrimCardPacking.dropping("a", at: CGPoint(x: 400, y: 10), in: [["a"], ["b"]], middles: ["b": 50]) == [[], ["a", "b"]],
      "the last card of a column leaves it empty until it is let go")
func step(_ id: String, _ way: BrimCardPacking.Step) -> [[String]]? { BrimCardPacking.stepping(id, way, in: board) }
check(step("b", .up) == [["b", "a"], ["c", "d", "e"]] && step("a", .up) == nil && step("e", .down) == nil && step("a", .left) == nil
          && step("b", .right) == [["a"], ["c", "b", "d", "e"]] && step("e", .left) == [["a", "b", "e"], ["c", "d"]] && step("zz", .up) == nil,
      "one step at a time, for the keyboard and VoiceOver")
check(BrimCardPacking.stepping("a", .right, in: [["a"], ["b"]]) == [["a", "b"]], "a column left empty goes")
for count in 1...14 {
    let list = cards((0..<count).map { ($0 < count / 3 ? "claude" : "codex", CGFloat([148, 168, 188, 266][$0 % 4])) })
    for columns in 1...4 {
        let p = BrimCardPacking.pack(list, columns: columns)
        let wanted = min(columns, count)
        check(p.columns.count == wanted && p.columns.allSatisfy { !$0.isEmpty }
                  && p.columns.flatMap { $0 }.sorted() == Array(0..<count)
                  && p.columns.allSatisfy { $0 == $0.sorted() }
                  && p.columns.map { $0[0] } == p.columns.map { $0[0] }.sorted()
                  && p.height == ends(p, list).max(),
              "\(count) cards in \(wanted) columns: every card once, in order, no empty column")
    }
    let p = BrimCardPacking.best(list, screenWidth: 1280, room: 900)
    check(p.panelWidth <= 1280 - 24, "\(count) cards: never wider than the screen")
}
check(BrimCardPacking.best(cards([("claude", 168)])).columns == [[0]]
          && BrimCardPacking.best(cards([("claude", 168)])).panelWidth == BrimCardPacking.singleColumnWidth,
      "one account: one card, one column wide")
check(BrimCardPacking.best(cards([("claude", 168), ("codex", 148)])).columns.count == 1, "two accounts stay in one column")
check(BrimCardPacking.best(cards(Array(repeating: ("codex", 148), count: 4))).columns == [[0, 1], [2, 3]],
      "four equal accounts: two and two, read down then across")
check(BrimCardPacking.best(cards(Array(repeating: ("codex", 148), count: 9)), screenWidth: 700, room: 900).columns.count == 2,
      "a narrow screen caps the columns")
for height in [121, 147, 171, 207, 243] as [CGFloat] {
    let p = BrimCardPacking.best(cards(Array(repeating: ("codex", height), count: 5)), screenWidth: 1512, room: 815)
    check(p.height <= 760, "five equal accounts of \(height): no one tall column (\(p.height))")
    check(p.stretchLimit >= p.stretch, "and the short column is stretched all the way (\(p.stretch))")
}
check(BrimCardPacking.best([]) == .empty, "no accounts: nothing to place")
let card = BrimCardPacking.Card(row(normal, "Backoffice")!)
var confirming = row(normal, "Backoffice")!
confirming.refreshFailed = true; confirming.resetUse = .working
check(BrimCardPacking.Card(confirming) == card, "a failed read or a reset under way moves no card to another column")

print("notch and mark")
func gauge(_ remaining: Double?, hours: Double?, of length: TimeInterval = BrimGauge.week, used: Bool = false) -> BrimGauge {
    BrimGauge(remaining: remaining, timeLeft: hours.map { $0 * 3600 }, length: length, used: used)
}
check(gauge(39, hours: 84).notch == 0.5 && gauge(39, hours: 84).behind, "less left than time left: the notch is coloured")
check(!gauge(46, hours: 84).behind && !gauge(80, hours: 84).behind, "within five points of even, or ahead: it is not")
check(!gauge(0, hours: 84).behind && gauge(0, hours: 84).fill == 0, "a spent limit is said by its red figure, not the notch")
check(gauge(39, hours: 63, used: true).fill == 0.61 && gauge(39, hours: 63, used: true).notch == 0.625
      && !gauge(39, hours: 63, used: true).behind && gauge(20, hours: 84, used: true).behind,
      "Used mirrors the line: the notch is the time gone, the colour means the same")
check(gauge(60, hours: nil).notch == nil && gauge(60, hours: 0).notch == nil && gauge(60, hours: -1).notch == nil
      && gauge(60, hours: 200).notch == nil && gauge(60, hours: 6, of: BrimGauge.fiveHours).notch == nil,
      "no reset time, a passed one, or one longer than the window: no notch")
check(gauge(nil, hours: 10).fill == 0 && !gauge(nil, hours: 10).behind && gauge(140, hours: 10).fill == 1,
      "an unknown reading fills nothing; one over 100 fills the line")
for left in stride(from: 0.0, through: 168, by: 0.5) {
    for remaining in stride(from: 0.0, through: 100, by: 5) {
        let g = gauge(remaining, hours: left), line = g.line(width: 90)
        if let x = line.notchX {
            check(x >= BrimGauge.inset && x <= 90 - BrimGauge.inset, "the notch stays on the line")
            check(!g.behind || line.fillEnd < x, "a coloured notch always stands past the fill (\(remaining) at \(left)h)")
        }
        check(line.fillEnd >= 0 && line.fillEnd <= 90 && (remaining == 0) == (line.fillEnd == 0), "the fill stays on the line")
    }
}
check(gauge(97, hours: 153).line(width: 94).fillEnd > 91, "97% left does not look as if it ended at the notch")
check(gauge(50, hours: 84).line(width: 90).fillEnd == 45 - BrimGauge.cutWidth / 2, "no crumb of fill beside the gap")
check(gauge(60, hours: 5).line(width: 8).notchX == nil, "a line too short for a notch has none")
let pieces = gauge(50, hours: 1).pieces(5, width: 90)
check(pieces.map(\.fill) == [1, 1, 0.5, 0, 0] && pieces.last!.range.upperBound == 90, "the cut line: two and a half hours of five")
check(gauge(50, hours: 1).pieces(7, width: 10).isEmpty, "and none where the gaps alone fill it")

func lights(_ five: Double?, _ week: Double?) -> [Int] {
    let ticks = BrimMark.ticks(fiveHour: five, weekly: week)
    return [ticks.prefix(5).filter(\.on).count, ticks.dropFirst(5).filter(\.on).count]
}
check(lights(1, 1) == [5, 7] && lights(0.6, 0.71) == [3, 5] && lights(0.01, 0.01) == [1, 1] && lights(0, 0.5) == [0, 4],
      "the mark lights a tick per hour and per day left; anything left lights one")
check(lights(0.9, 0) == [0, 0], "a spent week leaves no hours to spend")
check(lights(nil, 0.5) == [3, 4] && lights(nil, nil) == [0, 0], "no 5-hour window: the week answers for it; no reading: none lit")
check(BrimMark.ticks(fiveHour: 1, weekly: 1).allSatisfy {
    CGRect(origin: .zero, size: BrimMark.size).contains($0.rect)
}, "every tick is inside the mark")

print("customize")
let everyone = normal.groups.flatMap(\.rows).map(\.id)
check(normal.hiding([]) == normal && normal.hiding(Set(everyone)) == normal, "hiding none, or everyone, changes nothing")
let withoutFirst = normal.hiding([everyone[0], "claude:gone"])
check(withoutFirst.groups.flatMap(\.rows).map(\.id) == Array(everyone.dropFirst()) && withoutFirst.glyph == normal.glyph,
      "a hidden account leaves the panel, not the menu bar")
let marks = BrimMenuBarText.accountMarks(normal)
check(marks.count == everyone.count && marks[0].fiveHourFill == normal.groups[0].rows[0].fiveHour.remaining.map { $0 / 100 },
      "Accounts in the menu bar: a mark for each, in panel order")

print("shortcut")
let optionCommandU = KeyShortcut(keyCode: 32, modifiers: [.option, .command])
check(KeyShortcut(stored: "optionCommandU") == optionCommandU && KeyShortcut(stored: optionCommandU.stored) == optionCommandU,
      "the old fixed choice and the new spelling both read back")
check(KeyShortcut(stored: "off") == nil && KeyShortcut(stored: "") == nil && KeyShortcut(stored: "200+8") == nil
      && KeyShortcut(stored: "8+4") == nil, "nothing usable stored is no shortcut")
check(optionCommandU.label(character: "u") == "⌥⌘U"
      && KeyShortcut(keyCode: 49, modifiers: [.control, .shift]).label(character: nil) == "⌃⇧␣"
      && KeyShortcut(keyCode: 96, modifiers: []).label(character: nil) == "F5", "labels in the system's order")
check(KeyShortcut(keyCode: 0, modifiers: []).refusal == .needsModifier
      && KeyShortcut(keyCode: 0, modifiers: .shift).refusal == .needsModifier, "a key that types needs ⌘, ⌃ or ⌥")
let commandU = KeyShortcut(keyCode: 32, modifiers: .command)
check(commandU.refusal == nil && KeyShortcut(stored: commandU.stored) == commandU && commandU.takesFromApps,
      "⌘ and one key is allowed, stays chosen, and says what it takes from other apps")
check(KeyShortcut(keyCode: 32, modifiers: .option).refusal == nil && KeyShortcut(keyCode: 32, modifiers: .option).takesFromApps
      && KeyShortcut(keyCode: 32, modifiers: [.option, .shift]).takesFromApps, "so is ⌥ and one key, which types a character")
check(!optionCommandU.takesFromApps && !KeyShortcut(keyCode: 32, modifiers: .control).takesFromApps
      && !KeyShortcut(keyCode: 96, modifiers: []).takesFromApps, "the rest need no remark")
check(KeyShortcut(keyCode: 8, modifiers: [.command, .shift]).refusal == nil && KeyShortcut(keyCode: 96, modifiers: []).refusal == nil
      && KeyShortcut(keyCode: 49, modifiers: .control).refusal == nil, "any other combination is allowed")

let creditFormat = BrimPanelModel.Format(locale: Locale(identifier: "tr"))
let limitedMoney = BrimPanelModel.Credit(usedCents: 541, limitCents: 2000, enabled: true)
check(limitedMoney.text(used: true, format: creditFormat) == "$5,41 / $20,00", "credit used amount")
check(limitedMoney.text(used: false, format: creditFormat) == "$14,59 / $20,00", "credit remaining amount")
check(abs(limitedMoney.remainingPercent()! - 72.95) < 0.001, "credit remaining bar")
check(BrimPanelModel.Credit(usedCents: 541, enabled: true).text(used: false, format: creditFormat,
    localize: { _ in "%@ kullanıldı" }) == "$5,41 kullanıldı", "unlimited credit")
check(BrimPanelModel.Credit.zero.text(used: true, format: creditFormat) == "$0", "disabled credit")
check(BrimPanelModel.Credit(usedCents: 2500, limitCents: 2000, enabled: true).text(used: false, format: creditFormat) == "$0,00 / $20,00", "over limit clamps remaining")
check(row(model(BrimFixtures.normal()), "Backoffice")?.credit?.tableText(used: false, format: creditFormat) == "$0", "Codex missing balance is zero without disabled status")
check(row(model(BrimFixtures.normal()), "Main")?.credit == nil, "Claude unread stays unknown")

let menuMixed = model(BrimFixtures.snapshot([
    BrimFixtures.claude("high", "High", plan: "Max", five: 90, fiveIn: 60, weekly: 95, weeklyIn: 120),
    BrimFixtures.claude("low", "Low", plan: "Max", five: 5, fiveIn: 60, weekly: 20, weeklyIn: 120)
]))
let selected = BrimMenuSelection(windows: ["claude:high": ["fiveHour"], "claude:low": ["weekly"]])
for used in [false, true] {
    let face = BrimMenuBarText.face(.percent, model: menuMixed, selection: selected, used: used)
    check(face.fill == 0.05 && face.kind == .critical && face.text == (used ? "95%" : "5%"),
          "tightest text and mark use the same window; mark stays remaining (used=\(used))")
    let chosen = BrimMenuBarText.face(.selected, model: menuMixed, selection: selected, used: used)
    check(chosen.fill == 0.2 && chosen.kind == .low && chosen.text == nil,
          "selected mark uses the tightest selected window (used=\(used))")
}
let tightFace = BrimMenuBarText.face(.percent, model: menuMixed, selection: selected, used: false)
check(tightFace.fiveHourFill == 0.05 && tightFace.weeklyFill == 0.20,
      "tightest mode draws both windows of the account its text describes")
let usedFace = BrimMenuBarText.face(.percent, model: menuMixed, selection: selected, used: true)
check(usedFace.fiveHourFill == tightFace.fiveHourFill && usedFace.weeklyFill == tightFace.weeklyFill,
      "used text preserves remaining quota in both bars")
let unknownWeekly = model(BrimFixtures.snapshot([
    BrimFixtures.claude("unknown", "Unknown", plan: "Max", five: 35, fiveIn: 60, weekly: nil, weeklyIn: nil)
]))
check(unknownWeekly.glyph.fiveHourFill == 0.35 && unknownWeekly.glyph.weeklyFill == nil,
      "unknown weekly window stays unknown")
let unknownFive = model(BrimFixtures.noFiveHourCodex)
check(BrimMenuBarText.face(.percent, model: unknownFive, selection: .init(), used: false).fiveHourFill == nil,
      "unknown five-hour window stays unknown in tightest mode")
check(unreadable.glyph.fiveHourFill == nil && unreadable.glyph.weeklyFill == nil,
      "unreadable data draws only tracks")
check(model(BrimFixtures.normal(generatedMinutesAgo: 14)).glyph.fiveHourFill == normal.glyph.fiveHourFill,
      "stale readings retain the five-hour length")
let icon = BrimMenuBarText.face(.glyph, model: menuMixed, selection: selected, used: false)
check(icon.fiveHourFill == 0.9 && icon.weeklyFill == 0.95 && icon.fill == 0.9 && icon.kind == .critical && icon.text == nil,
      "icon keeps best headroom but warns about any tight window")
let modelWarning = model(BrimFixtures.snapshot([
    BrimFixtures.claude("model", "Model", plan: "Max", five: 90, fiveIn: 60,
                        weekly: 95, weeklyIn: 120, fable: 0, fableIn: 180),
    BrimFixtures.claude("high", "High", plan: "Max", five: 90, fiveIn: 60, weekly: 95, weeklyIn: 120)
]))
let modelIcon = BrimMenuBarText.face(.glyph, model: modelWarning, selection: .init(), used: false)
check(modelIcon.fill == 0.9 && modelIcon.kind == .critical, "icon warns about an exhausted model window")
let selectedModel = BrimMenuBarText.face(.selected, model: modelWarning,
    selection: .init(windows: ["claude:model": ["fable"]]), used: true)
check(selectedModel.fill == 0 && selectedModel.kind == .critical, "selected model window at zero retains critical metadata")
let noSelection = BrimMenuBarText.face(.selected, model: menuMixed, selection: .init(), used: false)
check(noSelection.fiveHourFill == icon.fiveHourFill && noSelection.weeklyFill == icon.weeklyFill,
      "no selected reading falls back to the icon account and its two windows")
let selectedSegments = selected.segments(rows: menuMixed.groups.flatMap(\.rows), used: false)
check(!BrimMenuBarText.showsCup(.selected, segments: selectedSegments), "selected readings hide the mark")
check(BrimMenuBarText.showsCup(.selected, segments: []), "empty selection falls back to the mark")
check(BrimMenuBarText.showsCup(.glyph, segments: selectedSegments), "icon mode keeps the mark")
check(BrimMenuBarText.showsCup(.percent, segments: selectedSegments), "tightest mode keeps the mark")
let staleFace = BrimMenuBarText.face(.percent, model: model(BrimFixtures.normal(), failed: true), selection: selected, used: false)
check(staleFace.dashed, "menu face preserves stale warning")


let moneyWords: [String: String] = ["Unlimited":"Sınırsız", "%@ credits":"%@ kredi", "Off":"Kapalı", "Credit limit reached":"Limit doldu", "%@ used":"%@ kullanıldı", "Promotional credit available":"Promosyon kredisi var"]
let moneyL: (String) -> String = { moneyWords[$0] ?? $0 }
check(BrimPanelModel.Credit.zero.tableText(used: true, format: creditFormat, localize: moneyL) == "$0 · Kapalı", "disabled credit table status")
let euroCredit = BrimPanelModel.Credit(usedCents: 541, limitCents: 2000, enabled: true, currency: "EUR", utilization: 80, spendLimitReached: true)
check(euroCredit.text(used: true, format: creditFormat) == "EUR 5,41 / EUR 20,00" && euroCredit.remainingPercent() == 20, "EUR and server utilization")
check(euroCredit.status(localize: moneyL) == "Limit doldu", "spend limit warning wording")
check(BrimPanelModel.WindowSpend(limit: 20, used: 5.41).text(used: false, format: creditFormat) == "$14,59 / $20,00", "window dollars follow remaining mode")
check(BrimPanelModel.Promotion(amount: nil, expiresAt: nil).text(format: creditFormat, localize: moneyL) == "Promosyon kredisi var", "unknown promotion amount has no invented value")
for (json, expected) in [
    (#"{"credits":{"balance":null,"hasCredits":false,"unlimited":false}}"#, "$0"),
    (#"{"credits":{"balance":null,"hasCredits":true}}"#, "$0"),
    (#"{"credits":{"balance":5.41,"hasCredits":true}}"#, "5,41 kredi"),
    (#"{"credits":{"balance":"12.75","hasCredits":true}}"#, "12,75 kredi"),
    (#"{"credits":{"balance":"bad","hasCredits":true}}"#, "$0"),
    (#"{"credits":{"balance":50,"hasCredits":false}}"#, "$0"),
    (#"{"credits":{"balance":true,"hasCredits":true}}"#, "$0"),
    (#"{"credits":{"balance":null,"hasCredits":false,"unlimited":true}}"#, "Sınırsız")
] {
    let parsed = CodexCredit.parse(rateLimits: try! JSONSerialization.jsonObject(with: Data(json.utf8)))!
    let credit = BrimPanelModel.Credit(usedCents: 0, enabled: true, codex: parsed)
    check(credit.text(used: false, format: creditFormat, localize: moneyL) == expected, "Codex credit \(json)")
}
var creditSnapshot = BrimFixtures.normal()
let codexIndex = creditSnapshot.accounts.firstIndex { $0.provider == "codex" }!
creditSnapshot.accounts[codexIndex].codexCredit = .init(balance: 12.75, spendControlReached: true)
let creditRoundTrip = try! JSONDecoder().decode(UsageSnapshot.self, from: JSONEncoder().encode(creditSnapshot))
let codexCreditRow = model(creditRoundTrip).groups.flatMap(\.rows).first { $0.id == creditSnapshot.accounts[codexIndex].id }!
check(codexCreditRow.credit?.text(used: false, format: creditFormat, localize: moneyL) == "12,75 kredi" && codexCreditRow.credit?.spendLimitReached == true, "Codex balance and warning survive snapshot and panel")

creditSnapshot.accounts[codexIndex].lastRefreshFailed = true
check(model(creditSnapshot).groups.flatMap(\.rows).first { $0.id == creditSnapshot.accounts[codexIndex].id }?.credit?.codex?.balance == 12.75, "failed Codex reading keeps the last known balance")

let staleRows = model(BrimFixtures.refreshFailure()).groups.flatMap(\.rows)
let staleClaude = staleRows.first { $0.provider == "claude" }!
check(staleClaude.refreshFailed && staleClaude.heldOver, "error dims first failed refresh")
check(staleClaude.refreshReading == "13:40", "failure row dates last successful reading")
check(staleClaude.refreshProblem?.contains("/login") == true && staleClaude.refreshProblem?.contains("Örnek tanı") == true, "tooltip keeps short and detailed reasons")
check(staleRows.first { $0.provider == "codex" }?.refreshReading.map { $0.split(separator: " ").count >= 3 } == true,
      "previous-day reading includes date")
var errorOnly = BrimFixtures.normal()
errorOnly.accounts[0].error = "failed"
check(model(errorOnly).groups.flatMap(\.rows).first { $0.id == errorOnly.accounts[0].id }?.refreshFailed == true, "error alone exposes failure")
var unknownCredit = creditSnapshot
unknownCredit.accounts[codexIndex].codexCredit = nil
check(model(unknownCredit).groups.flatMap(\.rows).first { $0.id == unknownCredit.accounts[codexIndex].id }?.credit == nil, "failed reading without known credit stays unknown")

var failedInventory = BrimFixtures.claudeResets
failedInventory["claude:.claude"]?.problem = .failed
let inventoryPanel = model(BrimFixtures.normal(), claudeResets: failedInventory)
check(inventoryPanel.groups.flatMap(\.rows).first { $0.id == "claude:.claude" }?.creditHeldOver == true, "failed credit inventory marks retained amount as old")

// A held-over reading's time: the clock today, the day without the year this year, the year otherwise.
let readNow = ISO8601DateFormatter().date(from: "2026-12-11T00:57:00Z")!
check(utc.reading(ISO8601DateFormatter().date(from: "2026-12-11T00:10:00Z")!, now: readNow) == "00:10", "today's reading is the clock")
check(utc.reading(ISO8601DateFormatter().date(from: "2026-12-10T23:33:00Z")!, now: readNow).contains("2026") == false,
      "yesterday's reading has no year")
check(utc.reading(ISO8601DateFormatter().date(from: "2025-12-30T10:00:00Z")!, now: readNow).contains("2025"),
      "last year's reading keeps its year")

// Gemini (GeminiUsage.swift): its own group after Codex, with the "Claude and GPT" weekly as the model line.
let geminiFleet = BrimFixtures.snapshot([
    #"{"id": "gemini:agy", "provider": "gemini", "label": "Gemini", "plan": "Pro", "isStale": false, "lastRefreshFailed": false, "refreshedAt": "\#(BrimFixtures.at(-1))", "sessionRemaining": 75, "sessionResetsAt": "\#(BrimFixtures.at(90))", "weeklyRemaining": 90, "modelRemaining": 49, "modelWindowName": "Claude and GPT", "modelResetsAt": "\#(BrimFixtures.at(60 * 50))"}"#,
    BrimFixtures.codex(".codex", "Info", plan: "Pro", five: 78, fiveIn: 185, weekly: 42, weeklyIn: 60 * 45, credits: 2),
    BrimFixtures.claude(".claude", "Main", plan: "Max 20x", five: 62, fiveIn: 134, weekly: 39, weeklyIn: 60 * 67),
])
let geminiPanel = model(geminiFleet)
let geminiRow = geminiPanel.groups.flatMap(\.rows).first { $0.provider == "gemini" }
check(geminiPanel.groups.flatMap(\.rows).map(\.provider) == ["claude", "codex", "gemini"],
      "Gemini comes after Claude and Codex")
check(geminiRow?.fiveHour.remaining == 75 && geminiRow?.weekly.remaining == 90, "Gemini's 5h and weekly columns")
check(geminiRow?.model?.name == "Claude and GPT" && geminiRow?.model?.cell.remaining == 49, "Gemini's model line")
check(geminiRow?.credit == nil && geminiRow?.hasNoResetCredits == true,
      "Gemini without a reported balance still has no reset credits")
check(geminiPanel.groups.flatMap(\.rows).first { $0.provider == "codex" }?.credit != nil, "Codex still does")

// Every Gemini limit, from the CLI's report through the published snapshot to the card: one title per
// family as Google names it, then its own 5-hour and weekly rows, in the CLI's order.
let agyReport = """
{"status": "SUCCESS", "command": {"name": "usage", "data": {"groups": [
  {"name": "Gemini Models", "buckets": [
    {"id": "gemini-5h", "window": "5h", "remaining_fraction": 0.78, "reset_time": "\(BrimFixtures.at(126))"},
    {"id": "gemini-weekly", "window": "weekly", "remaining_fraction": 0.65, "reset_time": "\(BrimFixtures.at(60 * 100))"}]},
  {"name": "Claude and GPT models", "buckets": [
    {"id": "3p-5h", "window": "5h", "remaining_fraction": 1, "reset_time": "\(BrimFixtures.at(300))"},
    {"id": "3p-weekly", "window": "weekly", "remaining_fraction": 0.39, "reset_time": "\(BrimFixtures.at(60 * 77))"}]},
  {"name": "Gemini 4 Argon", "buckets": [
    {"id": "gemini-argon-wtu-weekly", "window": "weekly", "remaining_fraction": 0.12, "reset_time": "\(BrimFixtures.at(60 * 130))"}]}]}}}
"""
guard case .usage(let agyMetrics, _, _) = GeminiUsage.parse(Data(agyReport.utf8)) else { fatalError("agy report does not parse") }
let agyUsage = AccountUsage(id: "gemini:agy", providerID: "gemini", accountLabel: "Gemini", metrics: agyMetrics,
                            refreshedAt: BrimFixtures.now, error: nil, codexCredit: CodexCredit(balance: 0))
let agySnapshot = UsageSnapshot.make(accounts: [agyUsage], launchHomes: [:], now: BrimFixtures.now)
let agyAccount = agySnapshot.accounts[0]
check(agyAccount.windowGroups?.map(\.name) == ["Gemini Models", "Claude and GPT models", "Gemini 4 Argon"],
      "the snapshot keeps every family under Google's name, in order")
check(agyAccount.windowGroups?.map { $0.windows.map(\.cadence) } == [["5h", "weekly"], ["5h", "weekly"], ["weekly"]],
      "and each family's own limits")
check(agyAccount.sessionRemaining == 78 && agyAccount.weeklyRemaining == 12 && agyAccount.modelRemaining == nil,
      "what ranks the account is the tightest 5h and the tightest weekly of any family")
let agyRoundTrip = try! JSONDecoder().decode(UsageSnapshot.self, from: try! JSONEncoder().encode(agySnapshot))
check(agyRoundTrip.accounts[0].windowGroups == agyAccount.windowGroups, "the groups survive the snapshot file")
let agyRow = model(agySnapshot).groups.flatMap(\.rows)[0]
check(agyRow.credit?.codex?.balance == 0 && agyRow.hasNoResetCredits,
      "Gemini shows zero AI credits and has no reset credits")
check(agyRow.colabUnits == nil, "Gemini has no Colab row without a balance")
var agyWithColab = agyUsage
agyWithColab.colabComputeUnits = 200
let colabSnapshot = UsageSnapshot.make(accounts: [agyWithColab], launchHomes: [:], now: BrimFixtures.now)
let colabRoundTrip = try! JSONDecoder().decode(UsageSnapshot.self, from: try! JSONEncoder().encode(colabSnapshot))
check(model(colabRoundTrip).groups.flatMap(\.rows)[0].colabUnits == 200,
      "Gemini's Colab balance survives the snapshot and reaches the panel")
var codexWithColab = BrimFixtures.normal()
let colabCodexIndex = codexWithColab.accounts.firstIndex { $0.provider == "codex" }!
codexWithColab.accounts[colabCodexIndex].colabComputeUnits = 200
let colabCodexRow = model(codexWithColab).groups.flatMap(\.rows).first { $0.provider == "codex" }
check(colabCodexRow.map { $0.colabUnits == nil } == true, "Codex has no Colab row")
check(agyRow.groups.map(\.name) == ["Gemini Models", "Claude and GPT models", "Gemini 4 Argon"], "the card titles each family")
check(agyRow.groups.map { $0.lines.map(\.window) } == [[.fiveHour, .weekly], [.fiveHour, .weekly], [.weekly]],
      "with one row per limit")
check(agyRow.groups[1].lines[0].cell.remaining == 100 && agyRow.groups[1].lines[0].reset == nil,
      "an untouched limit is full, with no countdown")
check(agyRow.groups[2].lines[0].cell.level == .low, "a family with 12% left reads low, like any other window")
let unknownReport = """
{"status": "SUCCESS", "command": {"name": "usage", "data": {"groups": [
  {"name": "Gemini Models", "buckets": [
    {"id": "gemini-5h", "window": "5h", "remaining_fraction": 0.5},
    {"id": "gemini-weekly", "window": "weekly", "disabled": true}]}]}}}
"""
guard case .usage(let unknownMetrics, _, _) = GeminiUsage.parse(Data(unknownReport.utf8)) else { fatalError("unknown report does not parse") }
let unknownRow = model(UsageSnapshot.make(accounts: [AccountUsage(id: "gemini:agy", providerID: "gemini", accountLabel: "Gemini",
                                                                  metrics: unknownMetrics, refreshedAt: BrimFixtures.now, error: nil)],
                                          launchHomes: [:], now: BrimFixtures.now)).groups.flatMap(\.rows)[0]
check(unknownRow.groups.first?.lines.map(\.cell.percentText) == ["%50", "—"] || unknownRow.groups.first?.lines.last?.cell.percentText == "—",
      "a limit Google did not state is drawn as —, not as spent or full")
check(unknownRow.groups.first?.lines.last?.cell.remaining == nil, "and carries no reading")
check(model(BrimFixtures.normal()).groups.flatMap(\.rows).allSatisfy { $0.groups.isEmpty },
      "Claude and Codex cards keep their own rows")

print("elevenlabs")
// One allowance of credits, from the API's answer through the published snapshot to the card. It has
// no 5-hour and no weekly limit, so nothing that ranks accounts or draws the menu bar may see it.
func elevenLabs(_ json: String, error: String? = nil) -> AccountUsage {
    let reading = ElevenLabsUsage.parse(Data(json.utf8))
    return AccountUsage(id: "elevenlabs:key", providerID: "elevenlabs", accountLabel: "ElevenLabs", planName: reading?.plan,
                        metrics: reading.map { [ElevenLabsUsage.metric($0)] } ?? [], refreshedAt: BrimFixtures.now, error: error,
                        codexCredit: reading?.left.map { CodexCredit(balance: $0) }, creditPeriod: reading?.period)
}
let elevenReset = Int(BrimFixtures.now.timeIntervalSince1970) + 12 * 86_400 + 9_000
let elevenUsage = elevenLabs(#"{"tier": "creator", "character_count": 97000, "character_limit": 100000, "character_refresh_period": "monthly_period", "voice_slots_used": 3, "voice_limit": 30, "next_character_count_reset_unix": \#(elevenReset)}"#)
let elevenSnapshot = try! JSONDecoder().decode(UsageSnapshot.self, from: try! JSONEncoder().encode(
    UsageSnapshot.make(accounts: [elevenUsage], launchHomes: [:], now: BrimFixtures.now)))
let elevenRow = model(elevenSnapshot).groups.flatMap(\.rows)[0]
check(elevenRow.groups.count == 1 && elevenRow.groups[0].lines.map(\.window) == [.credits(days: 30)], "one line, the credits")
let elevenLine = elevenRow.groups[0].lines[0]
check(elevenLine.cell.remaining == 3 && elevenLine.cell.level == .critical, "3% left reads like any other window")
check(elevenLine.reset?.relative == "12d 2h" && elevenLine.reset?.withinDay == false && elevenLine.reset?.minutes == 12 * 1440 + 150,
      "weeks away: days and hours (\(elevenLine.reset?.relative ?? "nil"))")
check(elevenLine.reset?.clock.contains(":") == false, "and a date in place of a weekday (\(elevenLine.reset?.clock ?? "nil"))")
check(elevenRow.credit?.codex?.balance == 3000 && elevenRow.creditPeriod == CreditPeriod(allowance: 100000, voices: 3, voiceLimit: 30, overage: nil, currency: nil) && elevenRow.hasNoResetCredits, "3,000 of 100,000, no resets")
check(elevenRow.headroom == nil && elevenRow.fiveHour.remaining == nil && elevenRow.weekly.remaining == nil, "nothing to rank it by")
check(turkishText.window(.credits(days: 30)) == (turkishWords["Credit"] ?? "Credit"), "labelled Credit")
var withEleven = BrimFixtures.normal()
withEleven.accounts += elevenSnapshot.accounts
let elevenFleet = model(withEleven), plain = model(BrimFixtures.normal())
check(elevenFleet.groups.last?.id == "elevenlabs", "after the others")
check(elevenFleet.glyph == plain.glyph && elevenFleet.tightest == plain.tightest, "an almost empty ElevenLabs leaves the menu bar as it was")
check(elevenFleet.groups.dropLast().flatMap(\.rows).filter(\.isBest).map(\.id) == plain.groups.flatMap(\.rows).filter(\.isBest).map(\.id)
          && elevenFleet.groups.last?.rows.contains(where: \.isBest) == false, "and the best picks too")
let elevenFailed = model(UsageSnapshot.make(accounts: [elevenLabs("", error: "ElevenLabs refused the API key")], launchHomes: [:], now: BrimFixtures.now))
    .groups.flatMap(\.rows)[0]
check(elevenFailed.groups.first?.lines.map(\.window) == [.credits(days: 30)] && elevenFailed.groups.first?.lines.first?.cell.remaining == nil,
      "never read: its own line, empty, and no weekly limit it does not have")
check(elevenFailed.credit == nil && elevenFailed.refreshFailed, "without a made-up balance")
check(["5h", "weekly", "credits-365"].map { BrimPanelModel.Window(cadence: $0) } == [.fiveHour, .weekly, .credits(days: 365)]
          && ["credits-", "credits-0", "credits--3", "monthly", ""].allSatisfy { BrimPanelModel.Window(cadence: $0) == nil }, "cadences")
check(BrimPanelModel.Window.credits(days: 30).parts == 4 && BrimPanelModel.Window.credits(days: 365).parts == 12, "weeks of a month, months of a year")

if failures > 0 { print("\(failures) check(s) failed"); exit(1) }
print("ALL PASS")

import Foundation

// `agy usage --json` as Antigravity CLI 1.5.22+ prints it, mapped onto UsageBar's windows.

var passed = 0, failed = 0
func check(_ name: String, _ cond: Bool) {
    if cond { passed += 1; print("PASS \(name)") } else { failed += 1; print("FAIL \(name)") }
}

func read(_ json: String) -> GeminiUsage.Reading { GeminiUsage.parse(Data(json.utf8)) }
func readCredits(_ json: String) -> Double? { GeminiUsage.credits(Data(json.utf8)) }
func metrics(_ reading: GeminiUsage.Reading) -> [UsageMetric] {
    if case .usage(let metrics, _, _) = reading { return metrics }
    return []
}

let creditsReport = #"{"conversation_id":"","status":"SUCCESS","response":"Remaining credits\t0\nUpgrade\thttps://antigravity.google/g1-upgrade\n","duration_seconds":0,"num_turns":0,"usage":{},"command":{"name":"credits","data":{"remaining_credits":0,"upgrade_uri":"https://antigravity.google/g1-upgrade"}}}"#
check("agy credits report preserves zero", readCredits(creditsReport) == 0)
check("agy credits reads a fraction",
      readCredits(#"{"status":"SUCCESS","command":{"name":"credits","data":{"remaining_credits":12.5}}}"#) == 12.5)
check("agy credits accepts a numeric string and camelCase",
      readCredits(#"{"status":"success","command":{"name":"credits","data":{"remainingCredits":"12.5"}}}"#) == 12.5)
check("agy credits ignores a log prefix", readCredits("agy: ready\n" + creditsReport) == 0)
check("agy credits rejects a failed command",
      readCredits(#"{"status":"ERROR","command":{"name":"credits","data":{"remaining_credits":0}}}"#) == nil)
check("agy credits rejects other commands",
      readCredits(#"{"status":"SUCCESS","command":{"name":"usage","data":{"remaining_credits":0}}}"#) == nil)
check("agy credits needs a balance",
      readCredits(#"{"status":"SUCCESS","command":{"name":"credits","data":{}}}"#) == nil)
check("agy credits rejects a negative balance",
      readCredits(#"{"status":"SUCCESS","command":{"name":"credits","data":{"remaining_credits":-1}}}"#) == nil)
check("agy credits rejects a boolean balance",
      readCredits(#"{"status":"SUCCESS","command":{"name":"credits","data":{"remaining_credits":true}}}"#) == nil)
check("agy credits rejects a non-finite balance",
      readCredits(#"{"status":"SUCCESS","command":{"name":"credits","data":{"remaining_credits":"Infinity"}}}"#) == nil)

let colabUsage = """
Current balance: 289.81 compute units
Usage rate: 1.54/hr
Active assignments: 1
"""
check("Colab reads a fractional balance", ColabUsage.balance(colabUsage) == 289.81)
check("Colab ignores an update banner", ColabUsage.balance("[colab] Update available\n" + colabUsage) == 289.81)
check("Colab accepts grouped digits", ColabUsage.balance("Current balance: 1,234.5 compute units") == 1234.5)
check("Colab signed-out output has no balance",
      ColabUsage.balance("https://accounts.google.com/o/oauth2/auth\nEnter the authorization code:") == nil)
check("Colab rejects a negative balance", ColabUsage.balance("Current balance: -5 compute units") == nil)

let colabIdentity = """
Auth provider: oauth2
Email:         someone@example.com
Audience:      colab
"""
check("Colab reads the signed-in address", ColabUsage.email(colabIdentity) == "someone@example.com")
check("Colab trims trailing punctuation", ColabUsage.email("Email: someone@example.com.") == "someone@example.com")
check("Colab may lack the email scope",
      ColabUsage.email("Email:         <unavailable: token has no userinfo.email scope>") == nil)
check("Colab without output has no address", ColabUsage.email("") == nil)

let full = """
{"status": "SUCCESS", "response": "Gemini Models\\t5h\\t99%",
 "command": {"name": "usage", "data": {"plan_tier": "Pro", "groups": [
  {"name": "Claude and GPT models", "buckets": [
    {"id": "3p-5h", "name": "Five Hour Limit Remaining", "window": "5h", "remaining_fraction": 1,
     "reset_time": "2026-12-12T23:00:00Z"},
    {"id": "3p-weekly", "name": "Weekly Limit Remaining", "window": "weekly",
     "remaining_fraction": 0.49494, "reset_time": "2026-12-15T13:10:02Z"}]},
  {"name": "Gemini Models", "buckets": [
    {"id": "gemini-5h", "name": "Five Hour Limit Remaining", "window": "5h",
     "remaining_fraction": 0.75, "reset_time": "2026-12-12T21:30:00.250Z"},
    {"id": "gemini-weekly", "name": "Weekly Limit Remaining", "window": "weekly",
     "remaining_fraction": 0.9}]},
  {"name": "Gemini 4 Argon", "buckets": [
    {"id": "gemini-argon-wtu-weekly", "name": "Weekly Limit Remaining", "window": "weekly",
     "remaining_fraction": 0, "reset_time": "2026-12-16T18:33:13Z"}]}]}}}
"""
let reading = read(full)
let m = metrics(reading)
let session = m.first { $0.kind == .session }
let weekly = m.first { $0.kind == .weeklyAll }
// Claude/GPT 5h 100, weekly 49.494; Gemini 5h 75, weekly 90; Argon weekly 0.
check("the account's 5h is the tightest 5h of any family", session?.remainingPercent == 75)
check("fractional-second reset times parse", session?.resetsAt == GeminiUsage.date("2026-12-12T21:30:00.250Z"))
check("the account's weekly is the tightest weekly of any family (Argon, spent)", weekly?.remainingPercent == 0
      && weekly?.resetsAt == GeminiUsage.date("2026-12-16T18:33:13Z"))
check("no separate model window: the card draws the families", m.filter { $0.kind == .weeklyModel }.isEmpty
      && m.filter { $0.kind != .other }.count == 2)
let listed = m.filter { $0.kind == .other }
check("every limit is listed, in the CLI's order, under Google's own family names",
      listed.map(\.id) == ["group:0:5h", "group:0:weekly", "group:1:5h", "group:1:weekly", "group:2:weekly"]
      && listed.map(\.modelName) == ["Claude and GPT models", "Claude and GPT models", "Gemini Models",
                                     "Gemini Models", "Gemini 4 Argon"])
check("an untouched limit has no reset, a used one keeps it",
      listed[0].resetsAt == nil && listed[1].resetsAt == GeminiUsage.date("2026-12-15T13:10:02Z"))
check("remaining is never read as used", abs(listed[1].remainingPercent - 49.494) < 0.0001 && listed[4].remainingPercent == 0)
check("a Gemini weekly with no reset time stays undated", listed[3].resetsAt == nil && abs(listed[3].remainingPercent - 90) < 0.0001)
if case .usage(_, let plan, _) = reading { check("plan tier is carried", plan == "Pro") } else { check("parsed", false) }

// camelCase spellings, no ids, no window field: the name decides.
let camel = """
{"status": "SUCCESS", "command": {"name": "usage", "data": {"groups": [
  {"displayName": "Gemini Models", "buckets": [
    {"displayName": "Five Hour Limit Remaining", "remainingFraction": 0.5, "resetTime": "2026-12-12T22:00:00Z"},
    {"displayName": "Weekly Limit Remaining", "remainingFraction": 0.25}]}]}}}
"""
let c = metrics(read(camel))
check("camelCase fields and name-only windows read", c.filter { $0.kind != .other }.map(\.kind) == [.session, .weeklyAll]
      && c.filter { $0.kind != .other }.map(\.remainingPercent) == [50, 25])

// A limit that does not state its remainder, or is disabled, stays listed as unknown ("—"): never
// spent, never full, and never what ranks the account.
let partial = """
{"status": "SUCCESS", "command": {"name": "usage", "data": {"groups": [
  {"name": "Gemini Models", "buckets": [
    {"id": "gemini-5h", "window": "5h"},
    {"id": "gemini-weekly", "window": "weekly", "remaining_fraction": 0.4},
    {"id": "gemini-x", "window": "weekly", "remaining_fraction": 0.1, "disabled": true}]}]}}}
"""
let p = metrics(read(partial))
check("unknown limits do not rank", p.filter { $0.kind != .other }.map(\.kind) == [.weeklyAll]
      && p.first { $0.kind == .weeklyAll }?.remainingPercent == 40)
check("but they are listed as unknown", p.filter { $0.kind == .other }.map(\.severity) == [.unknown, .fromUsedPercent(60), .unknown])

// Count-based buckets have no percentage to show.
check("a reading with nothing to show is a failure",
      read(#"{"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"id":"gemini-5h","remaining_amount":12}]}]}}}"#)
        == .failed(nil))

check("log lines around the answer are ignored", metrics(read("starting agy\n" + camel + "\nbye\n")).count == 4)
check("a report of unknowns alone is no reading",
      read(#"{"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[{"id":"gemini-5h","window":"5h"}]}]}}}"#) == .failed(nil))

// A spent five hours in another family is the account's 5h.
let fiveHourBinds = """
{"status": "SUCCESS", "command": {"name": "usage", "data": {"groups": [
  {"name": "Gemini Models", "buckets": [{"id": "gemini-5h", "window": "5h", "remaining_fraction": 1}]},
  {"name": "Claude and GPT models", "buckets": [
    {"id": "3p-5h", "window": "5h", "remaining_fraction": 0.1, "reset_time": "2026-12-12T22:00:00Z"},
    {"id": "3p-weekly", "window": "weekly", "remaining_fraction": 0.6, "reset_time": "2026-12-16T22:00:00Z"}]}]}}}
"""
let fb = metrics(read(fiveHourBinds))
check("Claude/GPT's spent 5h is the account's 5h", fb.first { $0.kind == .session }?.remainingPercent == 10
      && fb.first { $0.kind == .session }?.resetsAt == GeminiUsage.date("2026-12-12T22:00:00Z"))
check("the untouched Gemini 5h is still listed, full and undated",
      fb.first { $0.id == "group:0:5h" }.map { $0.remainingPercent == 100 && $0.resetsAt == nil } == true)

// Every family is always listed, untouched ones too, as Google's own panel does (CodexBar hid
// them and lost the Gemini rows whenever Gemini was full: steipete/codexbar#5414).
let idle = """
{"status": "SUCCESS", "command": {"name": "usage", "data": {"groups": [
  {"name": "Gemini Models", "buckets": [{"id": "gemini-weekly", "window": "weekly", "remaining_fraction": 1}]},
  {"name": "Claude and GPT models", "buckets": [
    {"id": "3p-5h", "window": "5h", "remaining_fraction": 1}, {"id": "3p-weekly", "window": "weekly", "remaining_fraction": 0.7}]}]}}}
"""
check("an untouched family stays listed", metrics(read(idle)).filter { $0.kind == .other }.map(\.modelName)
      == ["Gemini Models", "Claude and GPT models", "Claude and GPT models"])

// The other spellings CodexBar accepts: `bucketId`, a protobuf oneof, a bare `groups` payload.
let oneof = """
{"groups": [{"displayName": "Gemini Models", "buckets": [
  {"bucketId": "gemini-5h", "remaining": {"remainingFraction": 0.3}},
  {"bucketId": "gemini-weekly", "remaining": {"case": "remainingFraction", "value": 0.6}}]}]}
"""
check("bucketId, nested remaining and a bare payload read",
      metrics(read(oneof)).filter { $0.kind != .other }.map(\.remainingPercent) == [30, 60])
check("an unsuccessful report is not read as usage",
      read(#"{"status":"SUCCESS","command":{"name":"credits","data":{"groups":[]}}}"#) == .failed(nil))

// Failures.
check("signed out", read(#"{"status":"ERROR","error":"Not signed in. Run agy to sign in."}"#) == .signedOut)
check("signed out, hapi's wording", read(#"{"status":"ERROR","error":"Please sign in to view your quota"}"#) == .signedOut)
check("a plain-text sign-in page on stderr is signed out",
      GeminiUsage.reading(stdout: "", stderr: "Open https://accounts.google.com/o/oauth2/auth?client_id=x to continue") == .signedOut)
check("a vague 'login' word is not a sign-out", read(#"{"status":"ERROR","error":"login service busy"}"#) == .failed("login service busy"))
check("an error carrying a URL is not quoted", read(#"{"status":"ERROR","error":"see https://example.com/x"}"#) == .failed(nil))
check("other errors keep the CLI's words",
      read(#"{"status":"ERROR","error":"backend unavailable"}"#) == .failed("backend unavailable"))
check("not JSON", read("Usage of agy:\n  --add-dir") == .failed(nil))

// Version gate: `agy usage` arrived in 1.5.22.
check("1.5.1 is too old", GeminiUsage.version("1.5.1").map(GeminiUsage.supportsUsage) == false)
check("1.5.22 is enough", GeminiUsage.version("agy 1.5.22\n").map(GeminiUsage.supportsUsage) == true)
check("1.6.0 is enough", GeminiUsage.version("1.6.0").map(GeminiUsage.supportsUsage) == true)
check("2.0.3 is enough", GeminiUsage.version("2.0.3").map(GeminiUsage.supportsUsage) == true)
check("1.4.99 is too old", GeminiUsage.version("1.4.99").map(GeminiUsage.supportsUsage) == false)
check("no version, no answer", GeminiUsage.version("command not found") == nil)

// Who is signed in: `agy login --status` (1.5.30+), the usage report names no account.
check("the signed-in address is read", GeminiUsage.signedInEmail("Signed in as sam@example.com (Google OAuth).\n") == "sam@example.com")
check("a trailing period is not part of it", GeminiUsage.signedInEmail("Signed in as sam@example.com.") == "sam@example.com")
check("nothing else is an address", GeminiUsage.signedInEmail("Not signed in.") == nil
      && GeminiUsage.signedInEmail("Usage: agy login [flags]") == nil)
check("account commands need 1.5.30", !GeminiUsage.atLeast([1, 5, 29], GeminiUsage.accountCommandsVersion)
      && GeminiUsage.atLeast([1, 5, 30], GeminiUsage.accountCommandsVersion) && GeminiUsage.atLeast([1, 6, 0], GeminiUsage.accountCommandsVersion))

// The plan's name: only Antigravity's status line payload carries it (AntigravityStatusLine.swift).
let now = Date(timeIntervalSince1970: 1_800_000_000)
let payload = Data(#"{"agent_state":"idle","plan_tier":"Antigravity Starter Quota","email":"Sam@Example.com","version":"1.5.30"}"#.utf8)
let captured = AntigravityStatusLine.record(statusLine: payload, now: now)
check("the plan and its account are captured", captured?.planTier == "Antigravity Starter Quota" && captured?.email == "Sam@Example.com")
check("a payload without a plan captures nothing",
      AntigravityStatusLine.record(statusLine: Data(#"{"agent_state":"authenticating"}"#.utf8), now: now) == nil
      && AntigravityStatusLine.record(statusLine: Data(#"{"plan_tier":"  "}"#.utf8), now: now) == nil
      && AntigravityStatusLine.record(statusLine: Data("not json".utf8), now: now) == nil)
check("the plan shows only for the account it was captured from",
      AntigravityStatusLine.plan(captured, signedInEmail: "sam@example.com") == "Antigravity Starter Quota"
      && AntigravityStatusLine.plan(captured, signedInEmail: "other@example.com") == nil
      && AntigravityStatusLine.plan(captured, signedInEmail: nil) == nil)
var later = captured!; later.capturedAt = now.addingTimeInterval(60)
check("an unchanged plan is not rewritten", !AntigravityStatusLine.changes(later, from: captured))
var upgraded = later; upgraded.planTier = "Google AI Pro"
check("a new plan or account is", AntigravityStatusLine.changes(upgraded, from: captured)
      && AntigravityStatusLine.changes(later, from: nil))
let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("usagebar-agy-\(UUID().uuidString)")
let file = AntigravityStatusLine.stateFile(home: dir, stateDirName: ".usagebar")
try! AntigravityStatusLine.write(captured!, to: file)
let mode = (try? FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber)?.intValue
check("the file round-trips, owner-only", AntigravityStatusLine.read(file) == captured && mode == 0o600)
try? FileManager.default.removeItem(at: dir)

let ours = AntigravityStatusLine.command(at: "/Users/x/.usagebar/bin/usagebar")
let (fresh, merged) = AntigravityStatusLine.install(["trustedWorkspaces": ["/a"]], command: ours)
let line = merged["statusLine"] as? [String: Any]
check("install adds ours under Antigravity's own line, other keys kept", fresh == .write
      && line?["command"] as? String == ours && line?["stack_with_default"] as? Bool == true
      && merged["trustedWorkspaces"] != nil)
check("installing again changes nothing", AntigravityStatusLine.install(merged, command: ours).0 == .unchanged)
check("a status line of the user's own is never replaced",
      AntigravityStatusLine.install(["statusLine": ["type": "command", "command": "~/my.sh"]], command: ours).0 == .foreign)
check("ours from another program path is updated",
      AntigravityStatusLine.install(["statusLine": ["command": "/old/usagebar agy-statusline"]], command: ours).0 == .write)
let removed = AntigravityStatusLine.uninstall(merged)
check("remove takes out only ours", removed?["statusLine"] == nil && removed?["trustedWorkspaces"] != nil
      && AntigravityStatusLine.uninstall(["statusLine": ["command": "~/my.sh"]]) == nil)

print("\(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)

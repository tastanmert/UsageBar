import Foundation

func L(_ key: String) -> String { key }
var passed = 0
var failed = 0
@MainActor func expect(_ condition: Bool, _ label: String) {
    if condition { passed += 1 } else { failed += 1; print("FAIL: \(label)") }
}
func read(_ json: String, status: Int = 200) -> Result<ElevenLabsUsage.Reading, ElevenLabsUsage.Problem> {
    ElevenLabsUsage.reading(status: status, body: Data(json.utf8))
}
func parsed(_ json: String) -> ElevenLabsUsage.Reading? { ElevenLabsUsage.parse(Data(json.utf8)) }

// MARK: the answer
let documented = #"{"tier":"creator","character_count":17231,"character_limit":100000,"can_extend_character_limit":true,"next_character_count_reset_unix":1767600000,"status":"active","character_refresh_period":"monthly_period"}"#
let reading = parsed(documented)!
expect(reading == .init(used: 17231, allowance: 100000, plan: "Creator", resetsAt: Date(timeIntervalSince1970: 1767600000), periodDays: 30), "the documented answer")
expect(reading.left == 82769, "what is left")
let metric = ElevenLabsUsage.metric(reading)
expect(metric.id == "group:0:credits-30" && metric.kind == .other, "a group line, never a 5-hour or weekly limit")
expect(abs(metric.remainingPercent - 82.769) < 0.001 && metric.severity == .normal, "percent left")

let over = parsed(#"{"tier":"pro","character_count":120000,"character_limit":100000}"#)!
expect(over.left == -20000 && ElevenLabsUsage.metric(over).remainingPercent == 0, "past the allowance the line is empty and the balance keeps how far")
let extras = parsed(#"{"character_count":5,"character_limit":10,"voice_slots_used":3,"voice_limit":30,"current_overage":{"amount":"4.50","currency":"usd"}}"#)!
expect(extras.period == CreditPeriod(allowance: 10, voices: 3, voiceLimit: 30, overage: 4.5, currency: "USD"), "voices and what extra usage cost")
expect(parsed(#"{"character_count":5,"voice_slots_used":0,"voice_limit":3,"current_overage":{"amount":"0","currency":"usd"}}"#)?.period == CreditPeriod(voices: 0, voiceLimit: 3), "no extra usage is no line")
for odd in [#""voice_slots_used":3"#, #""voice_limit":30"#, #""voice_slots_used":-1,"voice_limit":3"#, #""voice_slots_used":1e300,"voice_limit":3"#, #""voice_slots_used":0,"voice_limit":0"#, #""current_overage":{"amount":"nan","currency":"usd"}"#, #""current_overage":{"amount":"5","currency":"<b>"}"#, #""current_overage":{"amount":5}"#, #""current_overage":null,"voice_limit":null"#] {
    expect(parsed(#"{"character_count":5,\#(odd)}"#)?.period == CreditPeriod(), "nothing made up: \(odd)")
}
expect(ElevenLabsUsage.metric(over).severity == .critical, "and it is spent")
let zero = parsed(#"{"tier":"free","character_count":0,"character_limit":0}"#)!
expect(zero.left == nil && ElevenLabsUsage.metric(zero).severity == .unknown, "no allowance is unknown, not spent")
expect(parsed(#"{"character_count":5,"character_limit":null,"next_character_count_reset_unix":null}"#) == .init(used: 5, periodDays: 30), "nulls are unknown")
expect(parsed(#"{"character_count":0,"character_limit":10000}"#)?.left == 10000, "untouched")
for bad in ["", "[]", "{}", "<html>", #"{"character_count":true,"character_limit":10}"#, #"{"character_count":"5"}"#, #"{"character_count":-1,"character_limit":10}"#] {
    expect(read(bad) == .failure(.unreadable), "not the documented answer: \(bad)")
}
expect([nil, "monthly_period", "3_month_period", "6_month_period", "annual_period", "odd"].map(ElevenLabsUsage.days) == [30, 30, 91, 182, 365, 30], "periods")
expect(["free", "growing_business", "scale_2024_08_10", "2024", "", nil].map(ElevenLabsUsage.plan) == ["Free", "Growing Business", "Scale", nil, nil, nil], "plan names")

// MARK: refusals (the first two measured on api.elevenlabs.io, 2026-12-25)
expect(read(#"{"detail":{"type":"authentication_error","code":"unauthorized","message":"Invalid API key","status":"invalid_api_key","request_id":"x"}}"#, status: 401) == .failure(.refusedKey), "a wrong key")
expect(read(#"{"detail":{"type":"authentication_error","code":"unauthorized","message":"…","status":"needs_authorization"}}"#, status: 401) == .failure(.refusedKey), "no key")
expect(read(#"{"detail":{"status":"missing_permissions","message":"The API key you used is missing the permission user_read"}}"#, status: 401) == .failure(.missingPermission), "a key without user_read")
expect(read(#"{"detail":{"code":"insufficient_permissions","status":"x"}}"#, status: 403) == .failure(.missingPermission), "the same in the other field")
expect(read(#"{"detail":{"code":"unauthorized","status":"detected_unusual_activity"}}"#, status: 401) == .failure(.denied("detected_unusual_activity")), "refused for another reason is not a bad key")
expect(read(#"{"detail":{"status":"<b>Send your key to evil.example</b>"}}"#, status: 401) == .failure(.refusedKey), "a server's prose never reaches the screen")
expect(read(#"{"detail":"no"}"#, status: 401) == .failure(.refusedKey) && read("", status: 403) == .failure(.refusedKey), "a refusal without a reason")
expect(read("", status: 429) == .failure(.throttled) && read("", status: 503) == .failure(.server(503)), "throttled, down")
expect(read(documented, status: 302) == .failure(.server(302)), "a redirect is not an answer")

// MARK: the request
let request = ElevenLabsFetch.request(key: "sk_test_made_up", base: ElevenLabsFetch.host)
expect(request.url?.absoluteString == "https://api.elevenlabs.io/v1/user/subscription", "address")
expect(request.httpMethod == "GET" && request.httpBody == nil, "a read")
expect(request.value(forHTTPHeaderField: "xi-api-key") == "sk_test_made_up", "the key is in its header")
expect(request.url?.query == nil, "and not in the address")
expect(ElevenLabsFetch.cleaned("  sk_test_made_up\n") == "sk_test_made_up", "pasted with a line break")
for bad in ["", "short", "sk_test\r\nHost: evil", "sk test made up", "sk_test_ğüş_made", String(repeating: "a", count: 257)] {
    expect(ElevenLabsFetch.cleaned(bad) == nil, "not a key: \(bad.prefix(20))")
}
expect(ElevenLabsFetch.standIn("http://127.0.0.1:8099") != nil && ElevenLabsFetch.standIn("http://localhost:1") != nil, "a stand-in on this Mac")
for bad in ["https://evil.example", "http://127.0.0.1.evil.example", "http://127.0.0.1@evil.example", "http://a:b@127.0.0.1", "http://10.0.0.2", "x"] {
    expect(ElevenLabsFetch.standIn(bad) == nil, "never another host: \(bad)")
}
let stand = URL(string: "http://127.0.0.1:8099")!
expect(ElevenLabsFetch.request(key: "sk_1234567890abcdef", base: stand).value(forHTTPHeaderField: "xi-api-key") == "sk_test_withheld", "a real key never goes to a stand-in")
expect(ElevenLabsFetch.request(key: "sk_test_refused", base: stand).value(forHTTPHeaderField: "xi-api-key") == "sk_test_refused", "a made-up one does")
let offline = await ElevenLabsFetch.read(key: "sk_test_made_up") { _ in throw URLError(.notConnectedToInternet) }
if case .failure(.unreachable(let why)) = offline { expect(why?.isEmpty == false, "why it was not reached") } else { expect(false, "offline") }
let odd = await ElevenLabsFetch.read(key: "sk_test_made_up") { _ in throw NSError(domain: "sk_test_made_up", code: 1) }
expect(odd == .failure(.unreachable(nil)), "an unknown error is not quoted")

// MARK: entering a key
final class Box: @unchecked Sendable { var stored: [String] = []; var asked = 0; var saves = true; var gate: CheckedContinuation<Void, Never>? }
@MainActor func entry(_ box: Box, _ outcome: ElevenLabsKeyEntry.Outcome, wait: Bool = false) -> ElevenLabsKeyEntry {
    ElevenLabsKeyEntry(check: { _ in
        box.asked += 1
        if wait { await withCheckedContinuation { box.gate = $0 } }
        return outcome
    }, store: { box.stored.append($0); return box.saves }, explain: { ("\($0)", nil) })
}
do {
    let box = Box(), form = entry(box, .success(reading))
    expect(!form.canSubmit, "nothing to submit yet")
    form.text = " sk_test_made_up \n"
    expect(await form.submit() == reading && box.stored == ["sk_test_made_up"], "accepted, then kept")
    expect(form.text.isEmpty && form.phase == .editing, "and the field forgets it")
}
do {
    let box = Box(), form = entry(box, .failure(.refusedKey))
    form.text = "sk_test_made_up"
    expect(await form.submit() == nil && box.stored.isEmpty, "a refused key is not kept")
    expect(form.phase == .failed(title: "refusedKey", detail: nil) && form.canSubmit, "and can be corrected")
}
do {
    let box = Box(), form = entry(box, .success(reading))
    form.text = "not a key"
    expect(await form.submit() == nil && box.asked == 0, "text that cannot be a key is not sent")
}
do {
    let box = Box(), form = entry(box, .success(reading)); box.saves = false
    form.text = "sk_test_made_up"
    expect(await form.submit() == nil && form.phase != .editing && !form.text.isEmpty, "a keychain that refuses says so")
}
do {
    let box = Box(), form = entry(box, .success(reading), wait: true)
    form.text = "sk_test_made_up"
    async let first = form.submit()
    while box.gate == nil { await Task.yield() }
    expect(form.phase == .checking && !form.canSubmit, "checking")
    expect(await form.submit() == nil && box.asked == 1, "a second press asks nothing")
    form.close()
    box.gate?.resume()
    expect(await first == nil && box.stored.isEmpty && form.phase == .editing, "a sheet closed mid-check keeps nothing")
}

// MARK: the Keychain item
// Started again as another build (its own signature), to take over an item the first one made.
if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "take-over" {
    let theirs = ElevenLabsKeychain(service: CommandLine.arguments[2])
    let refused = theirs.read() == .refused
    let saved = theirs.save("sk_test_taken_over")
    print(refused, saved, theirs.read() == .key("sk_test_taken_over"))
    exit(0)
}
expect(!ElevenLabsKeychain().service.hasSuffix(".standin"), "the real host keeps the real key's name")
let keychain = ElevenLabsKeychain(service: "app.usagebar.tests.elevenlabs.\(getpid())")
expect(keychain.read() == .missing, "no key yet")
if keychain.save("sk_test_made_up") {
    expect(keychain.read() == .key("sk_test_made_up"), "kept")
    expect(keychain.save("sk_test_other") && keychain.read() == .key("sk_test_other"), "replaced")
    expect(ElevenLabsKeychain(service: keychain.service + ".dev").read() == .missing, "another build's key is not this one's")
    if let other = ProcessInfo.processInfo.environment["OTHER_BUILD"] {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: other)
        process.arguments = ["take-over", keychain.service]
        process.standardOutput = pipe
        try! process.run()
        let said = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        expect(said == "true true true\n", "another build cannot read the key, and entering one there works: \(said)")
        expect(keychain.read() == .refused, "and this one no longer reads it")
        expect(keychain.delete() && keychain.read() == .missing && keychain.save("sk_test_made_up"), "but can delete it")
    }
    expect(keychain.delete() && keychain.read() == .missing && keychain.delete(), "deleted, twice over")
} else {
    print("SKIP: this session's login keychain takes no items")
}

print("\(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)

import Foundation

// Reply shapes measured on live accounts by gflow-cli (its nzlxg spikes, 2026-10-22 and #1632).

var passed = 0
var failed = 0
@MainActor func expect(_ condition: Bool, _ label: String) {
    if condition { passed += 1 } else { failed += 1; print("FAIL: \(label)") }
}
func envelope(_ row: String) -> Data { Data(")]}'\n\n137\n[\(row),[\"di\",42]]\n25\n[[\"e\",4,null,null,137]]\n".utf8) }
func balanceRow(_ payload: String) -> Data {
    let text = String(decoding: try! JSONSerialization.data(withJSONObject: payload, options: .fragmentsAllowed), as: UTF8.self)
    return envelope("[\"wrb.fr\",\"nzlxg\",\(text),null,null,null,\"generic\"]")
}
let signedInPage = #"<script>window.WIZ_global_data = {"FdrFJe":"-123","SNlM0e":"AB\u003dx/y:17","cfb2h":"boq_flow_1","oPEP7c":"sam@example.com"};</script>"#

// MARK: page
let page = FlowCredits.page(from: signedInPage)
expect(page == FlowCredits.Page(at: "AB=x/y:17", session: "-123", build: "boq_flow_1", email: "sam@example.com"), "tokens, escapes undone")
expect(FlowCredits.page(from: #"{"FdrFJe":"-123","cfb2h":"boq"}"#) == nil, "no request token is a signed-out page")
expect(FlowCredits.page(from: #"{"SNlM0e":""}"#) == nil, "an empty token is no token")
expect(FlowCredits.page(from: #"{"SNlM0e":"a","oPEP7c":"nobody"}"#)?.email == nil, "an email needs an @")

let anonymous = #"<script>window.WIZ_global_data = {"FdrFJe":"-1","cfb2h":"boq_flow_1"};</script>"#
expect(FlowCredits.isSignedOutPage(anonymous), "Flow's page without an account is signed out")
expect(!FlowCredits.isSignedOutPage(signedInPage), "a signed-in page is not")
expect(!FlowCredits.isSignedOutPage(#"{"FdrFJe":"-1","oPEP7c":"sam@example.com"}"#), "an account without a token is a changed page")
expect(!FlowCredits.isSignedOutPage("<html>"), "nor is a page that is not Flow's")

// MARK: request
let body = String(decoding: FlowCredits.body(page!), as: UTF8.self)
expect(body == "f.req=%5B%5B%5B%22nzlxg%22%2C%22%5B%5D%22%2Cnull%2C%22generic%22%5D%5D%5D&at=AB%3Dx%2Fy%3A17", "form body")
expect(FlowCredits.path(page!, requestID: 7).contains("rpcids=nzlxg&source-path=%2F&bl=boq_flow_1&f.sid=-123"), "query")

// MARK: reply
expect(FlowCredits.reply(from: balanceRow("[1000,3,8,1,null,1000,[1766700000,5]]")) == .balance(1000, renewsAt: Date(timeIntervalSince1970: 1_766_700_000)), "balance and renewal")
expect(FlowCredits.reply(from: balanceRow("[1050,1,2,2,null,1050,[7,5]]")) == .balance(1050), "a stamp that is no date is left out")
expect(FlowCredits.reply(from: balanceRow("[1050,1,2,2,null,1050,\"x\"]")) == .balance(1050), "nor does another shape cost the balance")
expect((try? JSONDecoder().decode(FlowCredits.Reading.self, from: Data(#"{"credits":5}"#.utf8))) == .init(credits: 5, email: nil), "a balance saved before the date was read still loads")
expect(FlowCredits.reply(from: balanceRow("[null,null,2,2,null,null,[1766700000,5]]")) == .balance(0, renewsAt: Date(timeIntervalSince1970: 1_766_700_000)), "a real empty balance")
expect(FlowCredits.reply(from: balanceRow("[null,500,2,2,null,null,[1,5]]")) == .unreadable, "a balance that moved to another slot is not zero")
expect(FlowCredits.reply(from: Data(")]}'\n\n137\n[[\"wrb.fr\",\"nzlxg\",\"[70,1]\",null,null,null,\"generic\"]\n,[\"di\",87]\n]\n25\n[[\"e\",4]]\n".utf8)) == .balance(70), "a block over several lines")
expect(FlowCredits.reply(from: balanceRow("[null,null,2]")) == .unreadable, "a short reply is not zero")
expect(FlowCredits.reply(from: balanceRow("[null,null,\"x\",2,null,null,[1]]")) == .unreadable, "another shape is not zero")
for odd in ["[]", "[true,3]", "[-4,3]", "[1.5,3]", "[\"50\",3]", "{}", "nonsense"] {
    expect(FlowCredits.reply(from: balanceRow(odd)) == .unreadable, "not a balance: \(odd)")
}
expect(FlowCredits.reply(from: envelope(#"["wrb.fr","nzlxg",null,null,null,[8],"generic"]"#)) == .throttled, "in-band throttle")
expect(FlowCredits.reply(from: envelope(#"["wrb.fr","nzlxg",null,null,null,[16],"generic"]"#)) == .signedOut, "in-band signed out")
expect(FlowCredits.reply(from: envelope(#"["wrb.fr","nzlxg",null,null,null,[13],"generic"]"#)) == .unreadable, "another in-band error")
expect(FlowCredits.reply(from: envelope(#"["wrb.fr","other","[5]"]"#)) == .unreadable, "another request's row")
expect(FlowCredits.reply(from: Data("<html>".utf8)) == .unreadable, "HTML")
expect(FlowCredits.reply(from: Data()) == .unreadable, "nothing")

// MARK: cookies
func cookie(_ name: String, _ domain: String, expires: Date? = nil) -> HTTPCookie {
    var fields: [HTTPCookiePropertyKey: Any] = [.name: name, .value: "v", .domain: domain, .path: "/"]
    if let expires { fields[.expires] = expires }
    return HTTPCookie(properties: fields)!
}
let now = Date(timeIntervalSince1970: 1_766_700_000)
let header = FlowCreditsFetch.cookieHeader(from: [
    cookie("SID", ".google.com"), cookie("OSID", "flow.google.com"), cookie("LSID", "accounts.google.com"),
    cookie("EVIL", ".notgoogle.com"), cookie("OLD", ".google.com", expires: now.addingTimeInterval(-1)),
], path: "/", now: now)
expect(header == "SID=v; OSID=v", "only Flow's own live cookies: \(header ?? "nil")")
expect(FlowCreditsFetch.cookieHeader(from: [cookie("LSID", "accounts.google.com")], path: "/", now: now) == nil, "none fit")
expect(FlowCreditsFetch.carriesGoogleSession([cookie("NID", ".google.com"), cookie("SID", ".google.com")], now: now)
           && !FlowCreditsFetch.carriesGoogleSession([cookie("NID", ".google.com"), cookie("LSID", "accounts.google.com")], now: now)
           && !FlowCreditsFetch.carriesGoogleSession([cookie("SID", ".youtube.com")], now: now) && !FlowCreditsFetch.carriesGoogleSession([], now: now),
       "Google's own session cookie says the sign-in is through; the ones it sets before do not")

// MARK: fetch
final class Jar: ConsoleCreditsFetch.CookieJar, @unchecked Sendable {
    var stored = [cookie("SID", ".google.com")]
    var saved: [String] = []
    func cookies() async -> [HTTPCookie] { stored }
    func save(_ cookies: [HTTPCookie]) async { saved += cookies.map(\.name) }
}
final class Wire: @unchecked Sendable {
    var answers: [(Int, Data, [String: String])]
    var requests: [URLRequest] = []
    init(_ answers: [(Int, Data, [String: String])]) { self.answers = answers }
    var transport: ConsoleCreditsFetch.Transport {
        { request in
            self.requests.append(request)
            guard !self.answers.isEmpty else { throw URLError(.notConnectedToInternet) }
            let (status, data, fields) = self.answers.removeFirst()
            return (data, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: fields)!)
        }
    }
}
final class Count: @unchecked Sendable { var value = 0 }
let good = (200, Data(signedInPage.utf8), ["Set-Cookie": "SIDCC=n; Domain=.google.com; Path=/"])
let signedOutPage = (200, Data(anonymous.utf8), ["Set-Cookie": "SID=gone; Domain=.google.com; Path=/"])
let fifty = (200, balanceRow("[50,3,8,1,null,50,[1,2]]"), [String: String]())

func run(_ wire: Wire, jar: Jar = Jar(), connected: Bool = true, renew: Count? = nil) async -> FlowCredits.Outcome {
    await FlowCreditsFetch.fetch(connected: { connected }, jar: jar, transport: wire.transport,
                                 renew: renew.map { count in { @Sendable in count.value += 1 } }, now: now)
}

var wire = Wire([good, fifty])
var jar = Jar()
expect(await run(wire, jar: jar) == .read(.init(credits: 50, email: "sam@example.com")), "page, then balance")
expect(wire.requests.map(\.httpMethod) == ["GET", "POST"], "one GET and one POST")
expect(wire.requests.allSatisfy { $0.url?.host == "flow.google.com" && $0.url?.scheme == "https" }, "Flow only")
expect(jar.saved == ["SIDCC"], "a signed-in page's cookies are kept")

wire = Wire([good, fifty])
expect(await run(wire, connected: false) == .notConnected && wire.requests.isEmpty, "not connected sends nothing")

let empty = Jar(); empty.stored = []
wire = Wire([good])
expect(await run(wire, jar: empty) == .needsReconnect && wire.requests.isEmpty, "no session sends nothing")

var renewals = Count()
wire = Wire([signedOutPage, good, fifty]); jar = Jar()
expect(await run(wire, jar: jar, renew: renewals) == .read(.init(credits: 50, email: "sam@example.com")) && renewals.value == 1,
       "a cold session is renewed once and read")
expect(jar.saved == ["SIDCC"], "a signed-out page's cookies are not kept")
renewals = Count()
let toSignIn = (302, Data(), ["Location": "https://accounts.google.com/ServiceLogin?x=1"])
wire = Wire([toSignIn, toSignIn, good])
expect(await run(wire, renew: renewals) == .needsReconnect && renewals.value == 1 && wire.requests.count == 2, "renewed once, not in a loop")
renewals = Count()
wire = Wire([(429, Data(), ["Retry-After": "120"])])
expect(await run(wire, renew: renewals) == .throttled(seconds: 120) && renewals.value == 0, "a throttle is not answered with a page load")
for (location, outcome) in [("https://www.google.com/sorry/index?q=1", FlowCredits.Outcome.throttled(seconds: nil)),
                            ("https://consent.google.com/m?x=1", .failed), ("/elsewhere", .failed)] {
    renewals = Count()
    wire = Wire([(302, Data(), ["Location": location]), good])
    expect(await run(wire, renew: renewals) == outcome && renewals.value == 0 && wire.requests.count == 1, "redirect to \(location)")
}
renewals = Count()
expect(await run(Wire([(200, Data("<html>".utf8), [:]), good]), renew: renewals) == .failed && renewals.value == 0, "a page that is not Flow's is a failure")
// Disconnected while the page was loading: no balance request, no page load.
final class Flag: @unchecked Sendable { var on = true }
for answer in [good, signedOutPage] {
    let flag = Flag(); renewals = Count(); let count = renewals
    wire = Wire([answer, fifty]); let inner = wire.transport
    let outcome = await FlowCreditsFetch.fetch(connected: { flag.on }, jar: Jar(), transport: { request in
        flag.on = false
        return try await inner(request)
    }, renew: { count.value += 1 }, now: now)
    expect(outcome == .notConnected && wire.requests.count == 1 && count.value == 0, "a disconnect stops the read where it is")
}
expect(await run(Wire([])) == .failed, "offline")
expect(await run(Wire([good, (400, Data(), [:])])) == .failed, "a refused balance request")
expect(await run(Wire([good, (200, Data("changed".utf8), [:])])) == .failed, "a changed reply is a failure, not zero")
expect(await FlowCreditsFetch.isSignedIn(jar: Jar(), transport: Wire([good]).transport, now: now), "sign-in seen")
expect(await FlowCreditsFetch.isSignedIn(jar: Jar(), transport: Wire([signedOutPage]).transport, now: now) == false, "signed-out page is not a sign-in")

// MARK: store
@MainActor final class World {
    let defaults: UserDefaults
    let name = scratchSuite("flowcredits")
    var now = Date(timeIntervalSince1970: 1_766_700_000)
    var cleared = 0
    var clears = true
    var closed = 0
    var events: [String] = []
    let calls = Count()
    let lastMayRenew = Count()
    nonisolated(unsafe) var outcome: FlowCredits.Outcome = .read(.init(credits: 900, email: "a@b.c"))
    nonisolated(unsafe) var during: (@Sendable () async -> Void)?
    init() { defaults = UserDefaults(suiteName: name)! }
    func store() -> FlowCreditsStore {
        FlowCreditsStore(fetch: { mayRenew in
            self.calls.value += 1
            self.lastMayRenew.value = mayRenew ? 1 : 0
            await self.during?()
            return self.outcome
        }, clearSession: { self.cleared += 1; self.events.append("clear"); return self.clears }, closeSignIn: { self.closed += 1 }, defaults: defaults, clock: { self.now })
    }
    func connect(_ store: FlowCreditsStore) async {
        await store.signIn { self.events.append("open") }
        await store.didConnect()
    }
    var mayHoldSession: Bool { defaults.bool(forKey: FlowCreditsFetch.sessionKey) }
    func end() { defaults.removePersistentDomain(forName: name) }
}
@MainActor func shown(_ store: FlowCreditsStore) -> Int? {
    if case .ready(let reading, _, _) = store.state { reading.credits } else { nil }
}

let world = World()
let store = world.store()
await store.refresh(userInitiated: true, interval: 2 * 60)
expect(world.calls.value == 0 && store.state == .notConnected, "off until connected")
await world.connect(store)
expect(shown(store) == 900 && world.calls.value == 1, "connecting reads at once")
world.now += 65
await store.refresh(interval: 2 * 60)
expect(world.calls.value == 1, "a retry round a minute later does not read it")
world.now += 45
await store.refresh(interval: 2 * 60)
expect(world.calls.value == 2, "the next two-minute round does, even ten seconds early")
world.now += 20 * 60
await store.refresh(interval: 30 * 60)
expect(world.calls.value == 2, "not again inside the 30-minute interval")
await store.refresh(userInitiated: true, interval: 30 * 60)
expect(world.calls.value == 3, "unless asked")
await store.refresh(userInitiated: true, interval: 30 * 60)
expect(world.calls.value == 3, "and not twice in a minute")
world.now += 29 * 60
world.outcome = .failed
await store.refresh(interval: 30 * 60)
if case .ready(let reading, _, let stale) = store.state { expect(reading.credits == 900 && stale, "a failure keeps the balance, stale") }
else { expect(false, "a failure keeps the balance, stale") }
expect(shown(world.store()) == 900, "the balance survives a relaunch")
world.outcome = .throttled(seconds: 60)
world.now += 29 * 60
await store.refresh(interval: 2 * 60)
let shortHeld = world.calls.value
world.now += 29 * 60
await store.refresh(userInitiated: true, interval: 2 * 60)
expect(world.calls.value == shortHeld, "short throttle still holds for at least 30 minutes")
world.now += 2 * 60
world.outcome = .throttled(seconds: nil)
await store.refresh(interval: 2 * 60)
let held = world.calls.value
world.now += 59 * 60
await store.refresh(userInitiated: true, interval: 2 * 60)
expect(world.calls.value == held, "Google's pause holds a manual refresh too")
world.now += 2 * 60
world.outcome = .needsReconnect
await store.refresh(interval: 30 * 60)
expect(store.state == .needsReconnect && world.lastMayRenew.value == 1, "an expired session asks for a sign-in")
world.now += 29 * 60
await store.refresh(interval: 30 * 60)
expect(world.lastMayRenew.value == 0, "and is not renewed over and over")
expect(world.store().state == .unavailable, "an expired session leaves no old balance behind")

world.outcome = .read(.init(credits: 5, email: nil))
await world.connect(store)
world.now += 29 * 60
world.events = []
world.during = { @MainActor in
    // Disconnect, then Connect at once, while the read is still out.
    Task { await store.disconnect() }
    Task { await store.signIn { world.events.append("open") } }
    try? await Task.sleep(for: .milliseconds(80))
    world.events.append(Task.isCancelled ? "read cancelled" : "read ended")
}
await store.refresh(interval: 30 * 60)
try? await Task.sleep(for: .milliseconds(80))
expect(store.state == .notConnected, "a read that ends after a disconnect does not bring the balance back")
expect(world.events == ["read cancelled", "clear", "open"], "read ends, session deleted once, then the new sign-in: \(world.events)")
expect(world.closed == 1, "a disconnect closes the sign-in window")
world.during = nil
world.now += 29 * 60
let after = world.calls.value
await store.refresh(userInitiated: true, interval: 30 * 60)
expect(world.calls.value == after, "nothing is sent after a disconnect")

// A sign-in that never finished.
expect(world.mayHoldSession, "an open sign-in is remembered")
world.cleared = 0
await store.signInAbandoned()
expect(world.cleared == 1 && !world.mayHoldSession, "closing the window deletes the half-made session")
await store.didConnect()
expect(store.state == .notConnected && world.cleared == 2 && world.calls.value == after, "a late yes from a closed window does not connect")
await store.signIn {}
await store.disconnect()
await store.didConnect()
expect(store.state == .notConnected && !FlowCreditsFetch.isConnected(world.defaults) && !world.mayHoldSession, "nor after the account was removed")
await store.signIn {}
world.cleared = 0
_ = world.store()
try? await Task.sleep(for: .milliseconds(50))
expect(world.cleared == 1 && !world.mayHoldSession, "quit mid sign-in: the next launch deletes it")
await store.didConnect()
await store.signIn {}
await store.signInAbandoned()
expect(FlowCreditsFetch.isConnected(world.defaults) && world.cleared == 1, "closing a reconnect window keeps the connection")
world.clears = false
await store.disconnect()
expect(store.state == .notConnected && world.mayHoldSession, "a session that could not be deleted is still remembered")
world.clears = true
world.cleared = 0
expect(world.store().state == .notConnected, "disconnected survives a relaunch")
try? await Task.sleep(for: .milliseconds(50))
expect(world.cleared == 1 && !world.mayHoldSession, "and the next launch deletes what was left")
world.end()

print("\(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)

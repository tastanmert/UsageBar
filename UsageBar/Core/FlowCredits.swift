import Foundation

/// Google Flow's credit balance: the pure half (parsing, answer classification, the state machine).
/// Google publishes no API for it, so the source is the request Flow's own page makes when it opens
/// (FlowCreditsFetch). Its reply is positional and undocumented: anything that does not look
/// exactly like a balance is a failed read, never zero.
enum FlowCredits {
    static let rpc = "nzlxg"

    /// What the signed-in Flow page carries for its own requests. `at` is the page's request token;
    /// a page without one is a signed-out page.
    struct Page: Equatable, Sendable {
        var at: String
        var session: String?
        var build: String?
        var email: String?
    }

    struct Reading: Equatable, Codable, Sendable {
        var credits: Int
        /// The Google account the session belongs to, to say when it is not the card's own.
        var email: String?
        /// When the plan's monthly credits come back, as Flow's own menu says.
        var renewsAt: Date? = nil
    }

    enum Outcome: Equatable, Sendable {
        case notConnected
        case needsReconnect
        case read(Reading)
        case failed
        /// Google asked for a pause (429, 503, or the same said inside a 200).
        case throttled(seconds: TimeInterval?)
    }

    enum State: Equatable, Sendable {
        case notConnected
        case needsReconnect
        case ready(Reading, readAt: Date, stale: Bool)
        /// Connected, with nothing read yet.
        case unavailable
    }

    /// A failed read keeps the last good balance, marked stale; an expired session drops it.
    static func next(_ state: State, _ outcome: Outcome, now: Date) -> State {
        switch outcome {
        case .notConnected: return .notConnected
        case .needsReconnect: return .needsReconnect
        case .read(let reading): return .ready(reading, readAt: now, stale: false)
        case .failed, .throttled:
            switch state {
            case .ready(let reading, let readAt, _): return .ready(reading, readAt: readAt, stale: true)
            case .needsReconnect: return .needsReconnect
            case .notConnected, .unavailable: return .unavailable
            }
        }
    }

    // MARK: The page

    /// Flow's page as Google serves it to nobody: its own data with no request token and no
    /// account. A page with an account and no token, or without Flow's data, is something else.
    static func isSignedOutPage(_ html: String) -> Bool {
        pageValue("FdrFJe", in: html) != nil && pageValue("SNlM0e", in: html) == nil && pageValue("oPEP7c", in: html) == nil
    }

    static func page(from html: String) -> Page? {
        guard let at = pageValue("SNlM0e", in: html), !at.isEmpty else { return nil }
        let email = pageValue("oPEP7c", in: html).flatMap { $0.contains("@") ? $0 : nil }
        return Page(at: at, session: pageValue("FdrFJe", in: html), build: pageValue("cfb2h", in: html), email: email)
    }

    /// One `"key":"value"` of the page's embedded data, with its JSON escapes undone.
    private static func pageValue(_ key: String, in html: String) -> String? {
        guard let range = html.range(of: "\"\(key)\":" + #""(?:[^"\\]|\\.)*""#, options: .regularExpression) else { return nil }
        let literal = html[range].dropFirst(key.count + 3)
        return (try? JSONSerialization.jsonObject(with: Data(literal.utf8), options: .fragmentsAllowed)) as? String
    }

    // MARK: The request

    static func path(_ page: Page, requestID: Int) -> String {
        var items = [("rpcids", rpc), ("source-path", "/")]
        if let build = page.build { items.append(("bl", build)) }
        if let session = page.session { items.append(("f.sid", session)) }
        items += [("hl", "en"), ("_reqid", String(requestID)), ("rt", "c")]
        return "/_/AiSandboxAngularFrontend/data/batchexecute?" + form(items)
    }

    static func body(_ page: Page) -> Data {
        Data(form([("f.req", #"[[["\#(rpc)","[]",null,"generic"]]]"#), ("at", page.at)]).utf8)
    }

    private static func form(_ items: [(String, String)]) -> String {
        let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return items.map { $0.0 + "=" + ($0.1.addingPercentEncoding(withAllowedCharacters: plain) ?? "") }
            .joined(separator: "&")
    }

    // MARK: The reply

    enum Reply: Equatable {
        case balance(Int, renewsAt: Date? = nil)
        case signedOut
        case throttled
        case unreadable
    }

    /// The reply is blocks of JSON between length lines; one block may span lines. The balance's row is
    /// `["wrb.fr","nzlxg","<payload as text>",…]`; a refused one has a null payload and a gRPC
    /// status in slot 5 (8 is "slow down", 16 is "not signed in").
    static func reply(from body: Data) -> Reply {
        let lines = String(decoding: body, as: UTF8.self).split(whereSeparator: \.isNewline)
        for block in lines.split(whereSeparator: { $0.allSatisfy(\.isNumber) }) {
            guard let rows = (try? JSONSerialization.jsonObject(with: Data(block.joined(separator: "\n").utf8))) as? [Any]
            else { continue }
            for case let row as [Any] in rows where row.count >= 3 && row[0] as? String == "wrb.fr" && row[1] as? String == rpc {
                if let payload = row[2] as? String {
                    let items = (try? JSONSerialization.jsonObject(with: Data(payload.utf8))) as? [Any]
                    guard let items, let credits = balance(items) else { return .unreadable }
                    return .balance(credits, renewsAt: renewal(items))
                }
                switch (row.count > 5 ? row[5] as? [Any] : nil)?.first.flatMap(integer) {
                case 8: return .throttled
                case 16: return .signedOut
                default: return .unreadable
                }
            }
        }
        return .unreadable
    }

    /// Slot 0 is the total Flow's own menu shows. Google leaves out fields equal to zero, so an
    /// empty balance arrives as null: that counts as 0 only when the rest of the reply keeps its
    /// known shape.
    static func balance(_ items: [Any]) -> Int? {
        guard let first = items.first else { return nil }
        if let value = integer(first) { return value >= 0 ? value : nil }
        guard first is NSNull, items.count >= 7, items[5] is NSNull,
              items[1] is NSNull || integer(items[1]) == 0,
              integer(items[2]) != nil, integer(items[3]) != nil, items[6] is [Any] else { return nil }
        return 0
    }

    /// Slot 6 is `[seconds, nanoseconds]`, the moment Flow's menu names under the balance
    /// (checked against it, 2026-12-25). Anything that is not a date of this century is left out.
    static func renewal(_ items: [Any]) -> Date? {
        guard items.count > 6, let stamp = items[6] as? [Any], let seconds = stamp.first.flatMap(integer),
              (1_600_000_000...4_000_000_000).contains(seconds) else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(seconds))
    }

    /// A whole JSON number; a boolean or a fraction is not one.
    private static func integer(_ value: Any) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return Int(exactly: number.doubleValue)
    }
}

import Foundation
import OSLog
import WebKit

/// Reads the Flow balance with the Google session the user created by signing in inside UsageBar
/// (ConsoleSignInWindowController.flow). A read is what Flow's page does when it opens: one GET of
/// `https://flow.google.com/`, then the page's own balance request. It spends no credits.
///
/// THE SESSION IS A WHOLE GOOGLE SIGN-IN, so the rules are the Console's (ConsoleCreditsFetch) and
/// then some:
/// - Its own persistent WebKit store, apart from the browser and from every other store here.
/// - Off until the user connects it. Without the connected flag nothing is sent.
/// - The Cookie header is built in memory for one request to `flow.google.com`, never logged,
///   written to disk or put in an error. Logs carry the step and the HTTP status only.
/// - `FlowCredits.rpc` is the only request ever posted. Redirects are refused.
/// - Disconnecting, removing the Gemini account, or leaving the sign-in half done deletes
///   everything in the store (FlowCreditsStore keeps `sessionKey` until that has happened).
enum FlowCreditsFetch {
    static let host = "flow.google.com"
    static let origin = URL(string: "https://flow.google.com")!
    /// Google's sign-in, which comes back to Flow.
    static let loginURL = URL(string: "https://accounts.google.com/ServiceLogin?continue=https%3A%2F%2Fflow.google.com%2F")!
    /// Never change it: the signed-in session lives under this id.
    static let storeID = UUID(uuidString: "B4E0C6D1-7A35-4F92-8C1E-2D90A7F3516B")!

    static let connectedKey = "flowCreditsConnected"
    /// Set from the moment the sign-in opens until the store has been emptied, so a session can
    /// never sit on disk with nothing pointing at it.
    static let sessionKey = "flowCreditsSession"
    static func isConnected(_ defaults: UserDefaults = .standard) -> Bool { defaults.bool(forKey: connectedKey) }

    @MainActor static var dataStore: WKWebsiteDataStore { ConsoleCreditsFetch.dataStore(id: storeID) }
    static var jar: ConsoleCreditsFetch.WebKitJar { ConsoleCreditsFetch.WebKitJar(storeID: storeID) }

    /// False when cookies are left; the store then tries again at the next launch.
    @MainActor static func clearSession() async -> Bool {
        // A web view that was just closed can still write a cookie after a pass, so the store has to
        // be empty a moment after it was cleared.
        for _ in 0..<4 {
            await dataStore.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
            try? await Task.sleep(for: .milliseconds(500))
            if await dataStore.httpCookieStore.allCookies().isEmpty { return true }
        }
        log.error("cookies left after clearing")
        return false
    }

    /// Whether Google has finished signing in: it sets this cookie after the last step, two-step
    /// verification included. Only its presence is looked at.
    static func carriesGoogleSession(_ cookies: [HTTPCookie], now: Date = Date()) -> Bool {
        cookies.contains {
            $0.name == "SID" && !$0.value.isEmpty && $0.domain.lowercased() == ".google.com" && ($0.expiresDate ?? .distantFuture) > now
        }
    }

    // MARK: Requests

    static func cookieHeader(from cookies: [HTTPCookie], path: String, now: Date) -> String? {
        let usable = cookies.filter { cookie in
            let domain = cookie.domain.lowercased()
            let fits = domain.hasPrefix(".") ? host == domain.dropFirst() || host.hasSuffix(domain) : host == domain
            guard fits, path.hasPrefix(cookie.path.isEmpty ? "/" : cookie.path) else { return false }
            return cookie.expiresDate.map { $0 > now } ?? true
        }
        return usable.isEmpty ? nil : HTTPCookie.requestHeaderFields(with: usable)["Cookie"]
    }

    static func request(path: String, body: Data?, cookie: String) -> URLRequest {
        var request = URLRequest(url: URL(string: origin.absoluteString + path)!,
                                 cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue(ConsoleCreditsFetch.signInUserAgent(), forHTTPHeaderField: "User-Agent")
        request.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        request.setValue(cookie, forHTTPHeaderField: "Cookie")
        if let body {
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue("application/x-www-form-urlencoded;charset=UTF-8", forHTTPHeaderField: "Content-Type")
            request.setValue("1", forHTTPHeaderField: "X-Same-Domain")
            request.setValue(origin.absoluteString, forHTTPHeaderField: "Origin")
            request.setValue(origin.absoluteString + "/", forHTTPHeaderField: "Referer")
        } else {
            request.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        }
        return request
    }

    private enum Answer {
        case ok(Data, fresh: [HTTPCookie])
        case signedOut
        case throttled(TimeInterval?)
        case failed
    }

    private static func send(_ step: String, path: String, body: Data? = nil, jar: ConsoleCreditsFetch.CookieJar,
                             transport: ConsoleCreditsFetch.Transport, now: Date) async -> Answer {
        guard let cookie = cookieHeader(from: await jar.cookies(), path: path, now: now) else { return .signedOut }
        guard let (data, reply) = try? await transport(request(path: path, body: body, cookie: cookie)),
              let http = reply as? HTTPURLResponse else {
            log.info("\(step, privacy: .public) status=none")
            return .failed
        }
        log.info("\(step, privacy: .public) status=\(http.statusCode, privacy: .public)")
        switch http.statusCode {
        case 200:
            let fields = http.allHeaderFields.reduce(into: [String: String]()) { result, pair in
                if let key = pair.key as? String, let value = pair.value as? String { result[key] = value }
            }
            return .ok(data, fresh: HTTPCookie.cookies(withResponseHeaderFields: fields, for: origin))
        case 300..<400:
            // Only Google's sign-in means signed out. Its "unusual traffic" page asks for a pause.
            let target = http.value(forHTTPHeaderField: "Location").flatMap { URL(string: $0, relativeTo: origin) }
            if target?.host == "accounts.google.com" { return .signedOut }
            return target?.path.hasPrefix("/sorry") == true ? .throttled(nil) : .failed
        case 401: return .signedOut
        case 429, 503:
            return .throttled(http.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init))
        default: return .failed
        }
    }

    // MARK: Reads

    private enum PageRead {
        case page(FlowCredits.Page)
        case other(FlowCredits.Outcome)
    }

    /// The signed-in page. Cookies are kept only from a page that proved to be signed in, so a
    /// signed-out answer cannot overwrite the session.
    private static func openPage(jar: ConsoleCreditsFetch.CookieJar, transport: ConsoleCreditsFetch.Transport,
                                 now: Date) async -> PageRead {
        switch await send("page", path: "/", jar: jar, transport: transport, now: now) {
        case .ok(let data, let fresh):
            let html = String(decoding: data, as: UTF8.self)
            guard let page = FlowCredits.page(from: html) else {
                if FlowCredits.isSignedOutPage(html) { return .other(.needsReconnect) }
                log.error("page not understood")
                return .other(.failed)
            }
            if !fresh.isEmpty { await jar.save(fresh) }
            return .page(page)
        case .signedOut: return .other(.needsReconnect)
        case .throttled(let seconds): return .other(.throttled(seconds: seconds))
        case .failed: return .other(.failed)
        }
    }

    private static func readOnce(connected: @Sendable () -> Bool, jar: ConsoleCreditsFetch.CookieJar, transport: ConsoleCreditsFetch.Transport,
                                 now: Date) async -> FlowCredits.Outcome {
        let page: FlowCredits.Page
        switch await openPage(jar: jar, transport: transport, now: now) {
        case .page(let opened): page = opened
        case .other(let outcome): return outcome
        }
        guard connected(), !Task.isCancelled else { return .notConnected }
        let path = FlowCredits.path(page, requestID: Int.random(in: 101_000...109_999))
        switch await send("balance", path: path, body: FlowCredits.body(page), jar: jar, transport: transport, now: now) {
        case .ok(let data, let fresh):
            switch FlowCredits.reply(from: data) {
            case .balance(let credits, let renewsAt):
                if !fresh.isEmpty { await jar.save(fresh) }
                return .read(FlowCredits.Reading(credits: credits, email: page.email, renewsAt: renewsAt))
            case .signedOut: return .needsReconnect
            case .throttled: return .throttled(seconds: nil)
            case .unreadable:
                log.error("balance reply not understood")
                return .failed
            }
        case .signedOut: return .needsReconnect
        case .throttled(let seconds): return .throttled(seconds: seconds)
        case .failed: return .failed
        }
    }

    /// One refresh. Google rotates its session cookies from inside a loaded page, so a session
    /// that looks signed out gets one real page load (`renew`) and one more try before the card
    /// asks for a new sign-in. `connected` is asked again before each step: a disconnect stops the
    /// read where it is.
    static func fetch(connected: @Sendable () -> Bool, jar: ConsoleCreditsFetch.CookieJar,
                      transport: ConsoleCreditsFetch.Transport = ConsoleCreditsFetch.liveTransport,
                      renew: (@Sendable () async -> Void)?, now: Date = Date()) async -> FlowCredits.Outcome {
        guard connected(), !Task.isCancelled else { return .notConnected }
        let first = await readOnce(connected: connected, jar: jar, transport: transport, now: now)
        guard first == .needsReconnect, let renew else { return first }
        guard connected(), !Task.isCancelled else { return .notConnected }
        await renew()
        guard connected(), !Task.isCancelled else { return .notConnected }
        return await readOnce(connected: connected, jar: jar, transport: transport, now: now)
    }

    /// Whether the store holds a working Flow session; the sign-in window asks after each page.
    static func isSignedIn(jar: ConsoleCreditsFetch.CookieJar,
                           transport: ConsoleCreditsFetch.Transport = ConsoleCreditsFetch.liveTransport,
                           now: Date = Date()) async -> Bool {
        guard case .page = await openPage(jar: jar, transport: transport, now: now) else { return false }
        return true
    }

    private static let log = Logger(subsystem: BrandPaths.appBundleID, category: "flow-credits")
}

/// Loads Flow once in a web view nobody sees, on the session's own store, so Google's page can
/// rotate the cookies. It clicks nothing, is gone within `limit`, and stops at once when the read
/// it belongs to is cancelled.
@MainActor
final class FlowSessionRenewer: NSObject, WKNavigationDelegate {
    private static let limit: Duration = .seconds(30)
    /// After the page is in, for its scripts to rotate the session.
    private static let settle: Duration = .seconds(6)

    private var loaded: CheckedContinuation<Void, Never>?
    private var ended = false

    static func renew() async { await FlowSessionRenewer().run() }

    private func run() async {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = FlowCreditsFetch.dataStore
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 1024, height: 768), configuration: configuration)
        view.customUserAgent = ConsoleCreditsFetch.signInUserAgent()
        view.navigationDelegate = self
        let timeout = Task { [weak self] in
            try? await Task.sleep(for: Self.limit)
            self?.finish()
        }
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !ended, !Task.isCancelled else { return continuation.resume() }
                loaded = continuation
                view.load(URLRequest(url: FlowCreditsFetch.origin))
            }
        } onCancel: {
            Task { @MainActor in self.finish() }
        }
        timeout.cancel()
        if view.url?.host == FlowCreditsFetch.host { try? await Task.sleep(for: Self.settle) }
        view.navigationDelegate = nil
        view.stopLoading()
    }

    private func finish() {
        ended = true
        loaded?.resume()
        loaded = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if webView.url?.host == FlowCreditsFetch.host { return finish() }
        // A page on the way (Google's sign-in passing the session on) gets a moment to move along.
        Task { [weak self] in
            try? await Task.sleep(for: Self.settle)
            self?.finish()
        }
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finish() }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { finish() }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { finish() }
}

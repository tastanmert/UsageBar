import Foundation

/// The one request UsageBar sends to ElevenLabs. The key travels in a header to `api.elevenlabs.io`
/// and nowhere else: redirects are refused (a custom header would follow one to another host), no
/// cookie or cache is kept, and neither the key nor an answer is ever logged.
enum ElevenLabsFetch {
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, Int)

    static let host = URL(string: "https://api.elevenlabs.io")!
    static let timeout: TimeInterval = 15
    /// Where a key is made.
    static let keysPage = URL(string: "https://elevenlabs.io/app/settings/api-keys")!

    /// What the user pasted, without the spaces and line breaks around it; nil when it cannot be a
    /// key, so nothing odd ever reaches a request header.
    static func cleaned(_ text: String) -> String? {
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (8...256).contains(key.count),
              key.unicodeScalars.allSatisfy({ $0.value > 0x20 && $0.value < 0x7F }) else { return nil }
        return key
    }

    static func request(key: String, base: URL = base) -> URLRequest {
        var request = URLRequest(url: base.appendingPathComponent("v1/user/subscription"),
                                 cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        // A stand-in only ever sees made-up keys (`sk_test_…`), whatever was typed into the field.
        let sent = base == host || key.hasPrefix(testKeyPrefix) ? key : testKeyPrefix + "withheld"
        request.setValue(sent, forHTTPHeaderField: "xi-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    static func read(key: String, transport: Transport = send) async -> Result<ElevenLabsUsage.Reading, ElevenLabsUsage.Problem> {
        do {
            let (body, status) = try await transport(request(key: key))
            return ElevenLabsUsage.reading(status: status, body: body)
        } catch {
            // The system's own sentence ("The Internet connection appears to be offline.").
            return .failure(.unreachable((error as? URLError)?.localizedDescription))
        }
    }

    static let testKeyPrefix = "sk_test_"
    static var isStandIn: Bool { base != host }

    /// The real host, or in a Debug build a stand-in on this Mac (`-UsageBarElevenLabsBase
    /// http://127.0.0.1:8099`), so refusals and timeouts can be tried without a key.
    static var base: URL {
        #if DEBUG
        if let stand = UserDefaults.standard.string(forKey: "UsageBarElevenLabsBase").flatMap(standIn) { return stand }
        #endif
        return host
    }

    /// Only this Mac may stand in: the override must never be a way to send the key elsewhere.
    static func standIn(_ text: String) -> URL? {
        guard let url = URL(string: text), url.scheme == "http", url.user == nil,
              ["127.0.0.1", "localhost"].contains(url.host) else { return nil }
        return url
    }

    static let send: Transport = { request in
        let (body, reply) = try await session.data(for: request, delegate: NoRedirects())
        return (body, (reply as? HTTPURLResponse)?.statusCode ?? 0)
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        // The request's own timeout restarts with every byte; this one bounds the whole read.
        configuration.timeoutIntervalForResource = 2 * timeout
        return URLSession(configuration: configuration)
    }()

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? { nil }
    }
}

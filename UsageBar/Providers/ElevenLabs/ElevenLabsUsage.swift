import Foundation

/// ElevenLabs credits as its own API reports them: `GET /v1/user/subscription` with an `xi-api-key`
/// (https://elevenlabs.io/docs/api-reference/user/subscription/get). Pure: request in, reading out,
/// so tests/elevenlabs pins every shape without a network or a key.
///
/// ElevenLabs has no 5-hour or weekly limit, only one allowance per billing period. It is carried as
/// the single line of a `group:` metric (UsageMetric.groupID, cadence "credits-<days>"), so the card
/// draws it and nothing that ranks accounts by their 5-hour and weekly windows ever sees it.
enum ElevenLabsUsage {
    struct Reading: Equatable, Sendable {
        var used: Double
        /// The period's allowance; nil when the answer states none (or zero), which is unknown, not spent.
        var allowance: Double?
        var plan: String?
        var resetsAt: Date?
        /// How long the allowance lasts, for the notch on its line.
        var periodDays = 30
        /// Custom voices kept, of how many the plan has room for.
        var voices: Int?
        var voiceLimit: Int?
        /// What usage past the allowance has cost so far this period.
        var overage: Double?
        var currency: String?

        /// Below zero when usage-based billing let the account go past its allowance.
        var left: Double? { allowance.map { $0 - used } }
        var period: CreditPeriod {
            CreditPeriod(allowance: allowance, voices: voices, voiceLimit: voiceLimit, overage: overage, currency: currency)
        }
    }

    enum Problem: Error, Equatable, Sendable {
        /// The key is wrong, deleted or disabled.
        case refusedKey
        /// The key works but may not read the user's subscription.
        case missingPermission
        /// Refused for another stated reason; ElevenLabs' own short code.
        case denied(String)
        case throttled
        case server(Int)
        /// A 200 whose body is not the documented answer.
        case unreadable
        case unreachable(String?)
    }

    static func reading(status: Int, body: Data) -> Result<Reading, Problem> {
        switch status {
        case 200: parse(body).map(Result.success) ?? .failure(.unreadable)
        case 401, 403: .failure(refusal(body))
        case 429: .failure(.throttled)
        default: .failure(.server(status))
        }
    }

    static func parse(_ body: Data) -> Reading? {
        guard let root = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let used = number(root["character_count"]), used >= 0 else { return nil }
        let allowance = number(root["character_limit"]).flatMap { $0 > 0 ? $0 : nil }
        let resets = number(root["next_character_count_reset_unix"]).flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil }
        var reading = Reading(used: used, allowance: allowance, plan: plan(root["tier"] as? String), resetsAt: resets,
                              periodDays: days(root["character_refresh_period"] as? String))
        // Two numbers or none: "3" alone says nothing.
        if let voices = count(root["voice_slots_used"]), let limit = count(root["voice_limit"]), limit > 0 {
            (reading.voices, reading.voiceLimit) = (voices, limit)
        }
        if let overage = root["current_overage"] as? [String: Any], let currency = currency(overage["currency"]),
           let amount = (overage["amount"] as? String).flatMap(Double.init) ?? number(overage["amount"]),
           amount.isFinite, amount > 0 {
            (reading.overage, reading.currency) = (amount, currency)
        }
        return reading
    }

    private static func count(_ value: Any?) -> Int? {
        number(value).flatMap { (0...1_000_000).contains($0) ? Int($0) : nil }
    }

    /// "usd" → "USD"; anything but a currency's three letters is not one.
    private static func currency(_ value: Any?) -> String? {
        guard let code = (value as? String)?.uppercased(), code.count == 3,
              code.unicodeScalars.allSatisfy({ ("A"..."Z").contains($0) }) else { return nil }
        return code
    }

    /// `{"detail": {"code": "unauthorized", "status": "invalid_api_key", …}}`. Which of the two
    /// fields carries the reason has changed over time, so both are asked.
    static func refusal(_ body: Data) -> Problem {
        let root = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        let detail = root?["detail"] as? [String: Any]
        let reasons = [detail?["status"], detail?["code"]].compactMap { ($0 as? String)?.lowercased() }
        if reasons.contains(where: { $0.contains("permission") }) { return .missingPermission }
        let aboutTheKey: Set<String> = ["invalid_api_key", "needs_authorization", "unauthorized", "invalid_authorization_header"]
        guard let other = reasons.first(where: { !aboutTheKey.contains($0) }), isCode(other) else { return .refusedKey }
        return .denied(other)
    }

    /// A short machine word and nothing else: what goes on screen from a server's answer.
    private static func isCode(_ text: String) -> Bool {
        (1...48).contains(text.count) && text.unicodeScalars.allSatisfy {
            ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "_"
        }
    }

    /// "creator" → "Creator", "growing_business" → "Growing Business", "scale_2024_08_10" → "Scale".
    static func plan(_ tier: String?) -> String? {
        guard let tier else { return nil }
        let words = tier.split(whereSeparator: { $0 == "_" || $0 == " " || $0 == "-" })
            .prefix { !($0.first?.isNumber ?? true) }
        let name = words.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
        return name.isEmpty ? nil : String(name.prefix(32))
    }

    static func days(_ period: String?) -> Int {
        switch period {
        case "3_month_period": 91
        case "6_month_period": 182
        case "annual_period": 365
        default: 30
        }
    }

    static func metric(_ reading: Reading) -> UsageMetric {
        let used = reading.allowance.map { min(100, reading.used / $0 * 100) }
        return UsageMetric(id: UsageMetric.groupID(group: 0, cadence: "credits-\(reading.periodDays)"),
                           kind: .other, label: "Credits", modelName: "ElevenLabs", usedPercent: used ?? 0,
                           severity: used.map(MetricSeverity.fromUsedPercent) ?? .unknown,
                           resetsAt: reading.resetsAt, isActive: false)
    }

    private static func number(_ value: Any?) -> Double? {
        guard let value = value as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID(),
              value.doubleValue.isFinite else { return nil }
        return value.doubleValue
    }
}

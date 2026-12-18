import Foundation

/// Reads the quota report of Google's own Antigravity CLI (`agy usage --json`, CLI 1.5.22 and later,
/// https://antigravity.google/docs/cli/commands/usage/). Pure: no process, no clock of its own, so
/// tests/gemini can pin every shape.
///
/// WHY THE CLI AND NOTHING ELSE. Google's terms forbid using Antigravity OAuth tokens in third-party
/// software, and allow running the unmodified CLI headless from another tool
/// (https://antigravity.google/docs/faq). CodexBar, the most used menu bar reader, dropped its OAuth
/// and internal-server sources for this one command (steipete/CodexBar docs/antigravity.md).
///
/// THE SHAPE. One group per metered model family, each with a five-hour and a weekly bucket that
/// report what is LEFT:
///
///     {"status": "SUCCESS", "command": {"name": "usage", "data": {"groups": [
///       {"name": "Gemini Models", "buckets": [
///         {"id": "gemini-5h", "name": "Five Hour Limit Remaining", "window": "5h",
///          "remaining_fraction": 0.99, "reset_time": "2026-11-01T12:00:00Z"}, ...]},
///       {"name": "Claude and GPT models", "buckets": [...]}]}}}
///
/// ON THE CARD, every limit as Google groups it: each family under its own name ("Gemini Models",
/// "Claude and GPT models", a model of its own such as "Gemini 4 Argon") with its own 5-hour and
/// weekly rows, every family always (`group:` metrics, UsageMetric.groupID). For everything that
/// ranks accounts the 5h and weekly are the tightest of each across families, as in CodexBar
/// (steipete/CodexBar docs/antigravity.md, "UI mapping").
///
/// NO RESETS TO SPEND. Antigravity's windows refill on their own. AI credits come from
/// `agy -p "/credits" --output-format json`, which makes no model call.
enum GeminiUsage {
    /// `agy usage` first shipped in this version. Older CLIs are never asked: what an unknown
    /// subcommand does there is not documented, and it must not become a prompt that spends quota.
    static let minimumVersion = [1, 5, 22]

    enum Reading: Equatable {
        case usage(metrics: [UsageMetric], plan: String?, email: String?)
        /// The CLI answered but has no signed-in Google account.
        case signedOut
        /// Anything else: the CLI's own words when it gave some (never a URL).
        case failed(String?)
    }

    /// "1.5.22" out of whatever `agy --version` printed; nil when there is no version in it.
    static func version(_ text: String) -> [Int]? {
        guard let match = text.range(of: #"\d+\.\d+\.\d+"#, options: .regularExpression) else { return nil }
        return text[match].split(separator: ".").compactMap { Int($0) }
    }

    /// `agy login`, `agy login --status` and `agy logout` arrived here (checked on 1.5.30's own
    /// `agy help login`); older CLIs are not asked who is signed in, and switching goes through `agy`.
    static let accountCommandsVersion = [1, 5, 30]

    static func supportsUsage(_ version: [Int]) -> Bool { atLeast(version, minimumVersion) }

    static func atLeast(_ version: [Int], _ minimum: [Int]) -> Bool {
        for (have, need) in zip(version, minimum) where have != need { return have > need }
        return version.count >= minimum.count
    }

    /// The address out of `agy login --status` ("Signed in as someone@example.com (Google OAuth)."),
    /// nil for anything else. The usage report names no account; this is the CLI's own answer.
    static func signedInEmail(_ output: String) -> String? {
        guard let range = output.range(of: #"Signed in as [^\s@()]+@[^\s()]+"#, options: .regularExpression)
        else { return nil }
        var email = String(output[range].dropFirst("Signed in as ".count))
        while let last = email.last, ".,;:".contains(last) { email.removeLast() }
        return email.isEmpty ? nil : email
    }

    /// One run's answer: the report on stdout, else on stderr, else a plain-text sign-in refusal.
    static func reading(stdout: String, stderr: String) -> Reading {
        var reading = parse(Data(stdout.utf8))
        if reading == .failed(nil), !stderr.isEmpty { reading = parse(Data(stderr.utf8)) }
        if reading == .failed(nil), isSignedOut(stdout + "\n" + stderr) { reading = .signedOut }
        return reading
    }

    static func parse(_ data: Data) -> Reading {
        guard let root = jsonObject(data) else { return .failed(nil) }
        let status = (root["status"] as? String)?.uppercased()
        let error = (root["error"] as? String).flatMap(said)
        let command = root["command"] as? [String: Any]
        if status != nil || command != nil {
            guard status == "SUCCESS", (command?["name"] as? String ?? "usage") == "usage" else {
                return isSignedOut(root["error"] as? String) ? .signedOut : .failed(error)
            }
        }
        // `command.data` from the CLI; a bare `groups` (or one wrapped in `response`/`summary`) is
        // the same payload without the envelope.
        let payload = command?["data"] as? [String: Any] ?? root["response"] as? [String: Any]
            ?? root["summary"] as? [String: Any] ?? root
        guard let groups = payload["groups"] as? [[String: Any]] else { return .failed(error) }
        let metrics = metrics(groups.map(Group.init))
        guard !metrics.isEmpty else { return .failed(error) }
        return .usage(metrics: metrics, plan: text(payload, "plan_tier", "planTier", "tier"),
                      email: text(payload, "email"))
    }

    static func credits(_ data: Data) -> Double? {
        guard let root = jsonObject(data), (root["status"] as? String)?.uppercased() == "SUCCESS",
              let command = root["command"] as? [String: Any], command["name"] as? String == "credits",
              let payload = command["data"] as? [String: Any],
              let balance = number(payload["remaining_credits"] ?? payload["remainingCredits"]),
              balance.isFinite, balance >= 0 else { return nil }
        return balance
    }

    // MARK: - Mapping

    struct Bucket {
        enum Window { case fiveHour, weekly }
        var id: String
        var window: Window?
        /// 0...100, nil when the bucket does not state it (never read as spent).
        var remaining: Double?
        var resetsAt: Date?

        init(_ raw: [String: Any]) {
            id = text(raw, "bucketId", "bucket_id", "id") ?? ""
            let name = text(raw, "name", "displayName") ?? ""
            let hint = [text(raw, "window") ?? "", id, name].joined(separator: " ").lowercased()
            if hint.contains("5h") || hint.contains("five") || hint.contains("5-hour") {
                window = .fiveHour
            } else if hint.contains("week") || hint.contains("7d") {
                window = .weekly
            } else {
                window = nil
            }
            // `remaining_fraction`, or a protobuf oneof: `remaining: {remainingFraction}` /
            // `remaining: {case: "remainingFraction", value}`.
            let nested = raw["remaining"] as? [String: Any]
            let fraction = number(raw["remaining_fraction"] ?? raw["remainingFraction"])
                ?? number(nested?["remainingFraction"] ?? nested?["remaining_fraction"])
                ?? ((nested?["case"] as? String) == "remainingFraction" ? number(nested?["value"]) : nil)
            remaining = fraction.flatMap { $0.isFinite ? min(max($0, 0), 1) * 100 : nil }
            if (raw["disabled"] as? Bool) == true { remaining = nil }
            // An untouched bucket reports `now + window` as its reset, which never counts down;
            // Antigravity shows no reset for a full bucket, and neither does UsageBar.
            resetsAt = (remaining ?? 0) >= 100 ? nil
                : (text(raw, "reset_time", "resetTime")).flatMap(GeminiUsage.date)
        }
    }

    struct Group {
        var name: String
        var buckets: [Bucket]

        init(_ raw: [String: Any]) {
            name = text(raw, "name", "displayName") ?? ""
            buckets = (raw["buckets"] as? [[String: Any]] ?? []).map(Bucket.init)
        }
    }

    static func metrics(_ groups: [Group]) -> [UsageMetric] {
        var listed: [UsageMetric] = []
        for (index, group) in groups.enumerated() {
            // What the card draws: every limit of every family, under Google's own family name, in
            // the CLI's order, untouched families included. A limit whose remainder the CLI did not
            // state (or marked disabled) stays on the card as "—", never as spent or as full.
            for bucket in group.buckets {
                guard let window = bucket.window else { continue }
                let cadence = window == .weekly ? "weekly" : "5h"
                let used = bucket.remaining.map { 100 - $0 } ?? 0
                listed.append(UsageMetric(id: UsageMetric.groupID(group: index, cadence: cadence),
                                          kind: .other, label: cadence,
                                          modelName: group.name.isEmpty ? "Quota" : group.name,
                                          usedPercent: used,
                                          severity: bucket.remaining == nil ? .unknown : .fromUsedPercent(used),
                                          resetsAt: bucket.resetsAt, isActive: false))
            }
        }
        // What ranks the account (menu bar, alerts, the `usagebar` CLI): the tightest 5-hour and the
        // tightest weekly limit across every family, as CodexBar's generic Session and Weekly do.
        let known = groups.flatMap(\.buckets).filter { $0.remaining != nil }
        var summary: [UsageMetric] = []
        for (window, id, kind, label) in [(Bucket.Window.fiveHour, "session", MetricKind.session, "Session"),
                                          (.weekly, "weekly_all", .weeklyAll, "Weekly")] {
            guard let tightest = binding(known.filter { $0.window == window }), let left = tightest.remaining else { continue }
            let used = 100 - left
            summary.append(UsageMetric(id: id, kind: kind, label: label, modelName: nil,
                                       usedPercent: used, severity: .fromUsedPercent(used),
                                       resetsAt: tightest.resetsAt, isActive: false))
        }
        // Nothing known means nothing to show: a report of unknowns alone is not a reading.
        guard !summary.isEmpty else { return [] }
        return (summary + listed).uniquingIDs()
    }

    /// The limit that binds: the least left, and on a tie the one shut longer.
    static func binding(_ buckets: [Bucket]) -> Bucket? {
        buckets.min { a, b in
            let left = (a.remaining ?? 100, b.remaining ?? 100)
            if left.0 != left.1 { return left.0 < left.1 }
            return (a.resetsAt ?? .distantPast) > (b.resetsAt ?? .distantPast)
        }
    }

    // MARK: - Helpers

    private static func jsonObject(_ data: Data) -> [String: Any]? {
        // The CLI may log before or after the answer.
        var data = data
        if let text = String(data: data, encoding: .utf8), let open = text.firstIndex(of: "{"),
           let close = text.lastIndex(of: "}"), open < close {
            data = Data(text[open...close].utf8)
        }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// What agy prints when no Google account is signed in (hapi's `AUTH_REQUIRED_PATTERNS`, plus the
    /// sign-in page it offers to open).
    static func isSignedOut(_ output: String?) -> Bool {
        guard let output = output?.lowercased() else { return false }
        return ["authentication required", "authentication failed", "please sign in", "not signed in",
                "not logged in", "signed out", "unauthenticated", "accounts.google.com/o/oauth2"]
            .contains { output.contains($0) }
    }

    /// The CLI's own sentence for the hover callout: one line, bounded, and never a URL (a sign-in
    /// link names the account).
    static func said(_ text: String) -> String? {
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init)?
            .trimmingCharacters(in: .whitespaces) ?? ""
        guard !line.isEmpty, !line.lowercased().contains("http") else { return nil }
        return line.count > 160 ? String(line.prefix(159)) + "…" : line
    }

    static func date(_ text: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }
}

private func text(_ raw: [String: Any], _ keys: String...) -> String? {
    for key in keys {
        if let value = raw[key] as? String {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
    }
    return nil
}

private func number(_ value: Any?) -> Double? {
    if let value = value as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID() { return value.doubleValue }
    if let value = value as? String { return Double(value) }
    return nil
}

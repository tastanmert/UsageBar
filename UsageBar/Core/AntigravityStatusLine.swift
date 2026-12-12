import Foundation

/// The Gemini plan's own name ("Google AI Pro", "Antigravity Starter Quota"), which Antigravity hands
/// only to a custom status line command: the `plan_tier` field of the JSON its interactive CLI pipes
/// to `statusLine.command` (https://antigravity.google/docs/cli/statusline/). No other command
/// prints it: not `agy usage --json`, not `agy login --status` (checked on 1.5.30).
///
/// So, the way CodexBar reads it (steipete/CodexBar docs/antigravity.md, "Read the official CLI
/// status line offline"), the user may install `usagebar agy-statusline` as that command
/// (Settings > Integrations, never on its own). It prints nothing, keeps Antigravity's own status
/// line (`stack_with_default`), and writes the plan and the address it belongs to under
/// `~/.usagebar`, only when they change. The card shows the plan only while that address is the
/// one `agy login --status` reports, so a switched account never wears the previous one's plan.
///
/// Foundation-only and pure apart from the two file helpers, shared by the app and the CLI.
enum AntigravityStatusLine {
    static let subcommand = "agy-statusline"
    static let stateFileName = "antigravity-plan.json"

    struct Record: Codable, Equatable {
        var planTier: String
        var email: String?
        var capturedAt: Date
    }

    static func command(at program: String) -> String { "\(program) \(subcommand)" }

    static func isOurs(_ command: String) -> Bool {
        command.hasSuffix(" " + subcommand) || command.contains(" \(subcommand) ")
    }

    static func settingsFile(home: URL) -> URL {
        home.appendingPathComponent(".gemini/antigravity-cli/settings.json")
    }

    static func stateFile(home: URL, stateDirName: String) -> URL {
        home.appendingPathComponent(stateDirName).appendingPathComponent(stateFileName)
    }

    // MARK: Capture

    /// The plan out of one status line payload; nil when it names none (the field is optional, and
    /// absent while the CLI is still signing in).
    static func record(statusLine data: Data, now: Date) -> Record? {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let tier = (object["plan_tier"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !tier.isEmpty else { return nil }
        let email = (object["email"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return Record(planTier: tier, email: (email?.isEmpty ?? true) ? nil : email, capturedAt: now)
    }

    /// Whether `fresh` says anything `stored` does not: the status line runs on every state change,
    /// and the file is rewritten only when the plan or its account moved.
    static func changes(_ fresh: Record, from stored: Record?) -> Bool {
        stored?.planTier != fresh.planTier || stored?.email?.lowercased() != fresh.email?.lowercased()
    }

    /// The plan to show for the account signed in now, or nil.
    static func plan(_ record: Record?, signedInEmail: String?) -> String? {
        guard let record, let captured = record.email?.lowercased(),
              let current = signedInEmail?.lowercased(), captured == current else { return nil }
        return record.planTier
    }

    // MARK: Files

    static func read(_ file: URL) -> Record? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(Record.self, from: data)
    }

    /// Owner-only, atomic. Throws so the CLI can exit non-zero; it never prints.
    static func write(_ record: Record, to file: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(record)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    // MARK: settings.json

    enum Install: Equatable {
        /// Already ours: nothing to write.
        case unchanged
        /// Someone else's status line is there: left as it is, never replaced.
        case foreign
        case write
    }

    /// What installing does to Antigravity's settings, and the settings to write when it writes.
    static func install(_ settings: [String: Any], command: String) -> (Install, [String: Any]) {
        let existing = settings["statusLine"] as? [String: Any]
        let current = existing?["command"] as? String ?? ""
        if isOurs(current) {
            if current == command, existing?["stack_with_default"] as? Bool == true,
               existing?["enabled"] as? Bool != false { return (.unchanged, settings) }
        } else if !current.isEmpty {
            return (.foreign, settings)
        }
        var line = existing ?? [:]
        line["type"] = "command"
        line["command"] = command
        // Antigravity's own status line stays; ours prints nothing below it.
        line["stack_with_default"] = true
        line.removeValue(forKey: "enabled")
        var merged = settings
        merged["statusLine"] = line
        return (.write, merged)
    }

    /// Takes out only a status line that is ours; nil when there is nothing of ours to take.
    static func uninstall(_ settings: [String: Any]) -> [String: Any]? {
        guard let command = (settings["statusLine"] as? [String: Any])?["command"] as? String,
              isOurs(command) else { return nil }
        var merged = settings
        merged.removeValue(forKey: "statusLine")
        return merged
    }
}

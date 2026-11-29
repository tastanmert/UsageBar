import Foundation

/// The providers' public status pages (Atlassian Statuspage's `/api/v2/summary.json`, which both
/// status.claude.com and status.openai.com serve). Only the components UsageBar's accounts run on
/// count: a page whose website or office add-in is slow says nothing about Claude Code or Codex.
/// Foundation only: the parse and the rule for when an incident is news are tested standalone
/// (tests/run-servicestatus-tests.sh).
enum ServiceStatusLogic {
    struct Page: Sendable {
        var providerID: String
        var name: String
        var api: URL
        var site: URL
        /// A component counts when its name contains one of these (case-insensitive).
        var components: [String]
    }

    static let pages: [Page] = [
        Page(providerID: "claude", name: "Claude",
             api: URL(string: "https://status.claude.com/api/v2/summary.json")!,
             site: URL(string: "https://status.claude.com")!,
             components: ["Claude Code", "Claude API"]),
        Page(providerID: "codex", name: "OpenAI",
             api: URL(string: "https://status.openai.com/api/v2/summary.json")!,
             site: URL(string: "https://status.openai.com")!,
             // Codex runs on the Responses API and a ChatGPT login.
             components: ["Codex", "Responses", "Login"]),
    ]

    /// Statuspage's indicator, in its own words.
    enum Indicator: String, Codable, Sendable, Comparable {
        case none, maintenance, minor, major, critical

        var isIncident: Bool { self != .none }

        private var rank: Int {
            switch self {
            case .none: 0
            case .maintenance: 1
            case .minor: 2
            case .major: 3
            case .critical: 4
            }
        }

        static func < (lhs: Indicator, rhs: Indicator) -> Bool { lhs.rank < rhs.rank }
    }

    struct Reading: Equatable, Sendable {
        /// The worst state among the components that count.
        var indicator: Indicator
        /// Those components that are not operational, worst first, as the page names them.
        var components: [String]
        var readAt: Date
    }

    /// A component's state in the page's words, as an indicator.
    static func indicator(component status: String) -> Indicator {
        switch status.lowercased() {
        case "operational": .none
        case "under_maintenance": .maintenance
        case "degraded_performance": .minor
        case "partial_outage": .major
        case "major_outage": .critical
        // A state this code does not know is still a problem of some kind.
        default: .minor
        }
    }

    /// nil for anything that is not a summary document: a failed read is not "operational".
    static func parse(_ data: Data, page: Page, now: Date) -> Reading? {
        struct Document: Decodable {
            struct Component: Decodable { var name: String; var status: String; var group: Bool? }
            var components: [Component]
        }
        guard let document = try? JSONDecoder().decode(Document.self, from: data) else { return nil }
        let watched = document.components.filter { component in
            component.group != true
                && page.components.contains { component.name.localizedCaseInsensitiveContains($0) }
        }
        let troubled = watched
            .map { (name: $0.name, indicator: indicator(component: $0.status)) }
            .filter(\.indicator.isIncident)
            .sorted { $0.indicator > $1.indicator }
        // "Claude API (api.anthropic.com)" reads as "Claude API"; a name listed twice (OpenAI has two
        // "Login" components) is said once.
        var names: [String] = []
        for item in troubled {
            let name = item.name.components(separatedBy: " (").first ?? item.name
            if !names.contains(name) { names.append(name) }
        }
        return Reading(indicator: troubled.first?.indicator ?? .none, components: names, readAt: now)
    }

    /// A reading older than this is not shown: the page could have recovered since.
    static let maxAge: TimeInterval = 30 * 60

    static func shown(_ reading: Reading?, now: Date) -> Reading? {
        guard let reading, reading.indicator.isIncident, now.timeIntervalSince(reading.readAt) <= maxAge
        else { return nil }
        return reading
    }

    /// What has been announced for one page, persisted so a relaunch during an incident does not
    /// announce it again.
    struct Announced: Codable, Equatable {
        var indicator: Indicator
        var at: Date
    }

    /// The same incident is not announced again within this long.
    static let quiet: TimeInterval = 6 * 3_600

    /// Whether this reading is news: an incident (maintenance is not), first seen or worse than the
    /// one announced, or the announced one is old enough to say again. A recovery clears the memory
    /// so the next incident speaks.
    static func announce(_ reading: Reading, last: Announced?) -> (notify: Bool, next: Announced?) {
        guard reading.indicator.isIncident else { return (false, nil) }
        guard reading.indicator != .maintenance else { return (false, last) }
        if let last, reading.indicator <= last.indicator, reading.readAt.timeIntervalSince(last.at) < quiet {
            return (false, last)
        }
        return (true, Announced(indicator: reading.indicator, at: reading.readAt))
    }
}

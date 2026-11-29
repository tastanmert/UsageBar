import Foundation

// Assertion harness for ServiceStatusLogic (compiled with UsageBar/Core/ServiceStatusLogic.swift).

var failures = 0
func expect(_ condition: Bool, _ name: String) {
    if condition { print("PASS \(name)") } else { failures += 1; print("FAIL \(name)") }
}

let now = Date(timeIntervalSince1970: 1_800_000_000)

let claude = ServiceStatusLogic.pages[0]
let openai = ServiceStatusLogic.pages[1]
func summary(_ components: [(String, String)], group: String? = nil) -> Data {
    var items = components.map { #"{"name":"\#($0.0)","status":"\#($0.1)"}"# }
    if let group { items.append(#"{"name":"\#(group)","status":"major_outage","group":true}"#) }
    return Data(#"{"page":{"id":"p"},"status":{"indicator":"minor"},"components":[\#(items.joined(separator: ","))]}"#.utf8)
}

// 1. Parse: only watched components count, worst first, names tidied.
do {
    let webOnly = ServiceStatusLogic.parse(summary([("claude.ai", "degraded_performance"),
                                                    ("Claude Code", "operational"),
                                                    ("Claude API (api.anthropic.com)", "operational")]),
                                           page: claude, now: now)
    expect(webOnly?.indicator == ServiceStatusLogic.Indicator.none && webOnly?.components == [],
           "a slow claude.ai alone is not an incident")
    let api = ServiceStatusLogic.parse(summary([("claude.ai", "major_outage"),
                                                ("Claude Code", "degraded_performance"),
                                                ("Claude API (api.anthropic.com)", "partial_outage")]),
                                       page: claude, now: now)
    expect(api?.indicator == .major, "the worst watched component sets the state")
    expect(api?.components == ["Claude API", "Claude Code"], "worst first, without the host in brackets")
    let login = ServiceStatusLogic.parse(summary([("Login", "degraded_performance"), ("Login", "degraded_performance"),
                                                  ("Image Generation", "major_outage")]),
                                         page: openai, now: now)
    expect(login?.indicator == .minor && login?.components == ["Login"], "OpenAI's two Login rows are said once")
    let codex = ServiceStatusLogic.parse(summary([("Codex in ChatGPT Desktop", "under_maintenance")]),
                                         page: openai, now: now)
    expect(codex?.indicator == .maintenance, "maintenance is read")
    let grouped = ServiceStatusLogic.parse(summary([("Claude Code", "operational")], group: "Claude API group"),
                                           page: claude, now: now)
    expect(grouped?.indicator == ServiceStatusLogic.Indicator.none, "a group row is not a component")
    expect(ServiceStatusLogic.indicator(component: "something_new") == .minor, "an unknown state is a problem")
    expect(ServiceStatusLogic.parse(Data("<html>".utf8), page: claude, now: now) == nil, "a non-document is no reading")
    expect(ServiceStatusLogic.parse(Data(#"{"status":{}}"#.utf8), page: claude, now: now) == nil,
           "a document without components is no reading")
}

// 2. Shown: incidents only, and only while fresh.
do {
    let incident = ServiceStatusLogic.Reading(indicator: .major, components: ["Claude Code"], readAt: now)
    expect(ServiceStatusLogic.shown(incident, now: now) != nil, "fresh incident is shown")
    expect(ServiceStatusLogic.shown(incident, now: now.addingTimeInterval(31 * 60)) == nil, "old reading is hidden")
    let fine = ServiceStatusLogic.Reading(indicator: .none, components: [], readAt: now)
    expect(ServiceStatusLogic.shown(fine, now: now) == nil, "operational is not shown")
    expect(ServiceStatusLogic.shown(nil, now: now) == nil, "no reading is not shown")
}

// 3. Announce: once per incident, again when worse or after the quiet period; maintenance silent.
do {
    func reading(_ i: ServiceStatusLogic.Indicator, _ t: TimeInterval) -> ServiceStatusLogic.Reading {
        .init(indicator: i, components: [], readAt: now.addingTimeInterval(t))
    }
    let (n1, a1) = ServiceStatusLogic.announce(reading(.minor, 0), last: nil)
    expect(n1 && a1?.indicator == .minor, "first incident speaks")
    let (n2, a2) = ServiceStatusLogic.announce(reading(.minor, 600), last: a1)
    expect(!n2 && a2 == a1, "same incident is quiet")
    let (n3, a3) = ServiceStatusLogic.announce(reading(.major, 900), last: a2)
    expect(n3 && a3?.indicator == .major, "a worse incident speaks")
    let (n4, _) = ServiceStatusLogic.announce(reading(.minor, 1_200), last: a3)
    expect(!n4, "an easing incident is quiet")
    let (n5, _) = ServiceStatusLogic.announce(reading(.major, 7 * 3_600), last: a3)
    expect(n5, "after the quiet period it speaks again")
    let (n6, a6) = ServiceStatusLogic.announce(reading(.none, 1_500), last: a3)
    expect(!n6 && a6 == nil, "recovery clears the memory")
    let (n7, _) = ServiceStatusLogic.announce(reading(.minor, 1_600), last: a6)
    expect(n7, "the next incident after recovery speaks")
    let (n8, a8) = ServiceStatusLogic.announce(reading(.maintenance, 0), last: nil)
    expect(!n8 && a8 == nil, "maintenance never speaks")
}

if failures > 0 { print("\(failures) FAILED"); exit(1) }
print("ALL PASS")

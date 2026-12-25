import Foundation

/// The launch defaults UsageBar shipped up to 0.88.16 are taken out of `state.json`, where pinning an
/// account had written them beside the pin. Nothing else a user stored may go with them.
@MainActor
func runLaunchDefaultChecks() {
    typealias Policy = LaunchPolicyStore.ProviderPolicy
    func stored(_ json: String) -> Policy {
        (try? JSONDecoder().decode(Policy.self, from: Data(json.utf8))) ?? Policy()
    }
    // As 0.88.16 wrote them when an account was pinned (claude) or set back to Smart (codex).
    let claude = stored(#"""
        {"mode":"manual","pinnedAccountID":"claude:a","pinnedHome":"/a","permissionMode":"bypass",
         "startMode":"continue","model":"fable","effort":"high","fallbackModel":"opus","fallbackEffort":"ultracode"}
        """#)
    let codex = stored(#"""
        {"mode":"auto","permissionMode":"bypass","startMode":"continue","model":"gpt-5.6-sol","effort":"xhigh"}
        """#)
    check("launch defaults: the stored entries were read", claude.permissionMode == .bypass && codex.effort == "xhigh")

    var pinned = Policy()
    pinned.mode = .manual
    pinned.pinnedAccountID = "claude:a"
    pinned.pinnedHome = "/a"
    check("launch defaults: the old claude set goes and the pin stays",
          claude.withoutRetiredDefaults("claude") == pinned)
    check("launch defaults: the old codex set goes", codex.withoutRetiredDefaults("codex") == Policy())
    check("launch defaults: a second pass changes nothing", pinned.withoutRetiredDefaults("claude") == pinned)
    check("launch defaults: one provider's set is not the other's",
          codex.withoutRetiredDefaults("claude") == codex && claude.withoutRetiredDefaults("codex") == claude)

    // One field away from the old set is somebody's own entry: every field of it stays.
    let edits: [(String, (inout Policy) -> Void)] = [
        ("permission", { $0.permissionMode = .plan }), ("no permission", { $0.permissionMode = nil }),
        ("start", { $0.startMode = nil }), ("model", { $0.model = "opus" }), ("effort", { $0.effort = "max" }),
        ("fallback model", { $0.fallbackModel = nil }), ("fallback effort", { $0.fallbackEffort = "high" }),
        ("fallback flags", { $0.fallbackArgs = "--verbose" }),
    ]
    for (name, edit) in edits {
        var own = claude
        edit(&own)
        check("launch defaults: an entry with its own \(name) is left whole",
              own != claude && own.withoutRetiredDefaults("claude") == own)
    }
}

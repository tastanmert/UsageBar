import SwiftUI

// MARK: - Accounts

/// The account list as the snapshot names it, a card per provider, plus profile folders found on
/// disk. Add, rename, sign in again, monitor and remove run their own flows, each started by the user.
struct BrimAccountsPane: View {
    @AppStorage("brimDisplayMode") private var creditDisplayMode = "remaining"
    let data: BrimSettingsData
    var actions = BrimSettingsActions()
    @Environment(\.colorScheme) private var scheme
    @Environment(\.brimSettingsColumns) private var columns

    var body: some View {
        let theme = BrimTheme.glass(scheme)
        let table = data.accounts
        VStack(alignment: .leading, spacing: BrimSettingsLayout.gap) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(String(format: L("%d accounts"), table.count))
                        .font(.system(size: 13)).foregroundStyle(theme.text2)
                    Spacer(minLength: 12)
                    Button(L("Scan for profiles"), action: actions.rescan)
                        .buttonStyle(BrimSettingsButtonStyle())
                    // BRIM-GATE: adding an account writes into a profile folder (BrimFeatures.providerHomeMutation);
                    // only from this button.
                    Button(L("Add account…")) { actions.addAccount?() }
                        .buttonStyle(BrimSettingsButtonStyle(prominent: true))
                        .disabled(actions.addAccount == nil)
                }
                if !table.untracked.isEmpty {
                    (Text(L("Found but not monitored:")) + Text(verbatim: " ")
                        + Text(verbatim: table.untracked.joined(separator: ", ")).font(.system(size: 11, design: .monospaced)))
                        .font(.system(size: 12)).foregroundStyle(theme.text2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 4)
            if table.groups.isEmpty {
                BrimSettingsCard {
                    Text(emptyText).font(.system(size: 12)).foregroundStyle(theme.text2)
                        .padding(.horizontal, 12).padding(.vertical, 14)
                }
            } else if columns == 2, table.groups.count > 1 {
                HStack(alignment: .top, spacing: BrimSettingsLayout.gap) {
                    provider(table.groups[0], theme)
                    VStack(alignment: .leading, spacing: BrimSettingsLayout.gap) {
                        ForEach(table.groups.dropFirst()) { provider($0, theme) }
                    }
                }
            } else {
                ForEach(table.groups) { provider($0, theme) }
            }
        }
    }

    private func provider(_ group: BrimAccountsTable.Group, _ theme: BrimTheme) -> some View {
        BrimSettingsGroup(title: BrimProviderName.of(group.id), accessory: { newSessions(group, theme) }) {
            if !["gemini", "elevenlabs"].contains(group.id), LaunchPolicyStore.shared.mode(group.id) == .manual {
                launchAccount(group)
                BrimSettingsDivider()
            }
            ForEach(Array(group.rows.enumerated()), id: \.element.id) { index, row in
                // From the names on, so the marks read as one column.
                if index > 0 { BrimSettingsDivider().padding(.leading, 42) }
                accountRow(row, theme)
            }
        }
    }

    /// Where the provider's new sessions start (`LaunchPolicyStore`, which the `usagebar` command reads).
    @ViewBuilder
    private func newSessions(_ group: BrimAccountsTable.Group, _ theme: BrimTheme) -> some View {
        if group.id == "gemini" {
            // Antigravity keeps one Google login per Mac (GeminiProvider.swift), so there is
            // nothing to route between.
            Text(L("One Google sign-in per Mac")).font(.system(size: 12)).foregroundStyle(theme.text2).lineLimit(1)
        } else if group.id == "elevenlabs" {
            // Nothing of it runs in a terminal: there are no sessions to route.
            EmptyView()
        } else {
            HStack(spacing: 8) {
                Text(L("New sessions")).font(.system(size: 12)).foregroundStyle(theme.text2).lineLimit(1)
                BrimSegmented(options: [(LaunchPolicyStore.Mode.auto, L("Smart")), (.manual, L("Manual")), (.off, L("Off"))],
                              selection: Binding(get: { LaunchPolicyStore.shared.mode(group.id) },
                                                 set: { actions.setMode(group.id, $0) }))
            }
            .help(L("Smart opens each new session on the account with the most quota left. Manual always uses the account you pick. Off leaves the choice to you."))
        }
    }

    /// With Manual, the account they start on.
    private func launchAccount(_ group: BrimAccountsTable.Group) -> some View {
        let pinned = LaunchPolicyStore.shared.policy(group.id).pinnedAccountID
        return BrimSettingsRow(title: L("Account for new sessions")) {
            Picker("", selection: Binding(get: { pinned ?? "" },
                                          set: { if !$0.isEmpty { actions.pin(group.id, $0) } })) {
                if pinned == nil { Text(L("Choose an account")).tag("") }
                ForEach(group.rows.filter(\.monitored)) { Text(verbatim: $0.name).tag($0.id) }
            }
            .labelsHidden().fixedSize()
            .accessibilityLabel(L("Account for new sessions"))
        }
    }

    private var emptyText: String {
        data.panel.banner == .unavailable ? L("Usage data unavailable.") : L("No accounts yet.")
    }

    /// Who it is on the left; on the right what needs doing, or the resets left, and the switch.
    /// The renewal date, the credit and the folder are on hover and in the menu.
    private func accountRow(_ row: BrimAccountsTable.Row, _ theme: BrimTheme) -> some View {
        let now = Date()
        let panelRow = data.panel.groups.flatMap(\.rows).first { $0.id == row.id }
        let credit = panelRow?.credit.map {
            L("Credit") + ": " + $0.tableText(
                used: creditDisplayMode == "used",
                format: BrimPanelModel.Format(locale: Locale(identifier: AppLocale.identifier)), localize: L)
        }
        return HStack(spacing: 12) {
            BrimProviderMark(provider: row.provider, size: 18, ink: theme.text).frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(verbatim: row.name).font(.system(size: 13, weight: .medium)).foregroundStyle(theme.text)
                        .truncationMode(.middle).layoutPriority(1)
                    if let plan = row.plan {
                        Text(verbatim: plan).font(.system(size: 12)).foregroundStyle(theme.text2)
                    }
                    if case .known(let renewal) = row.renewal, let ends = renewal.accessEnds(now: now) {
                        Text(String(format: L("Ends %@"), Self.shortDate(ends, now: now)))
                            .font(.system(size: 12)).monospacedDigit().foregroundStyle(theme.warn)
                    }
                }
                .lineLimit(1)
                // Which login this is; the folder while the account has not named itself yet.
                Text(verbatim: row.email ?? row.folder).font(.system(size: 12)).foregroundStyle(theme.text2)
                    .lineLimit(1).truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .help([row.email, row.folder, Self.renewalHelp(row.renewal, now: now), credit]
                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n"))
            state(row, panelRow, theme)
            // The switch is UsageBar's own setting (its defaults only).
            Toggle("", isOn: Binding(get: { row.monitored },
                                     set: { on in actions.setMonitored?(row.id, on) }))
                .toggleStyle(.switch).labelsHidden().controlSize(.small)
                .tint(theme.accent)
                .disabled(actions.setMonitored == nil)
                .help(L("Monitor"))
                .accessibilityLabel(row.name + " " + L("Monitor"))
            Menu {
                renewalItem(row, now: now)
                if let credit { Text(verbatim: credit) }
                if row.renewal != nil || credit != nil { Divider() }
                if row.provider != "elevenlabs" {
                    Button(L("Reveal profile in Finder")) { actions.revealFolder(row.folder) }
                    Divider()
                }
                // Renaming, signing in and removing write to the account or UsageBar's list: each
                // its own flow behind a confirmation.
                Button(L("Rename")) { actions.rename?(row.id) }.disabled(actions.rename == nil)
                if row.provider == "elevenlabs" {
                    Button(L("Change API key") + "…") { actions.changeKey?() }.disabled(actions.changeKey == nil)
                } else {
                    Button(L("Sign in again")) { actions.signIn?(row.id) }.disabled(actions.signIn == nil)
                }
                if row.provider == "gemini" {
                    // One Google login per machine: switching is agy's own sign-out and sign-in.
                    Button(L("Switch account…")) { actions.switchAccount?(row.id) }
                        .disabled(actions.switchAccount == nil)
                }
                Button(L("Remove account…")) { actions.remove?(row.id) }.disabled(actions.remove == nil)
                if row.strandedCodexAttempt {
                    Divider()
                    // BRIM-GATE: deletes UsageBar's own record only; nothing goes to the provider.
                    Button(L("Clear pending Codex reset attempt…")) { actions.clearCodexAttempt?(row.id) }
                        .disabled(actions.clearCodexAttempt == nil)
                }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 12, weight: .semibold)).foregroundStyle(theme.text2)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help(row.provider == "elevenlabs" ? String(format: L("Actions for %@"), row.name)
                : L("UsageBar signs in, renames or removes an account only when you ask. Removing moves the profile folder to the Trash."))
            .accessibilityLabel(String(format: L("Actions for %@"), row.name))
        }
        .padding(.horizontal, 12).padding(.vertical, 8).frame(minHeight: 48)
    }

    /// What the account needs from the user, or what is wrong with its reading; with neither, the
    /// resets it has left.
    @ViewBuilder
    private func state(_ row: BrimAccountsTable.Row, _ panelRow: BrimPanelModel.Row?, _ theme: BrimTheme) -> some View {
        if let panelRow, panelRow.needsSignIn {
            // The verdict LoginStatusStore holds, not a guess from the error's wording (which is
            // translated, so the keyword match in `login(_:)` misses it).
            Button(panelRow.signingIn ? L("Signing in…") : L("Sign in again")) { actions.signIn?(row.id) }
                .buttonStyle(BrimSettingsButtonStyle(ink: theme.critical))
                .disabled(actions.signIn == nil || panelRow.signingIn)
        } else if let panelRow, panelRow.refreshFailed {
            VStack(alignment: .trailing, spacing: 2) {
                Text(panelRow.refreshFailureTitle)
                if let reading = panelRow.refreshReading { Text(reading) }
            }
            .font(.system(size: 11)).foregroundStyle(theme.text2).lineLimit(1).fixedSize()
            .help([panelRow.refreshReading.map { String(format: L("Could not refresh · %@ data"), $0) }, panelRow.refreshProblem]
                .compactMap { $0 }.joined(separator: "\n\n"))
        } else if row.login == .signedIn, row.provider == "elevenlabs" {
            // No resets to count: what is left is the whole story.
            if let credit = panelRow?.credit {
                Text(credit.tableText(used: false, format: BrimPanelModel.Format(locale: Locale(identifier: AppLocale.identifier)), localize: L))
                    .font(.system(size: 12)).monospacedDigit().foregroundStyle(theme.text).lineLimit(1).fixedSize()
            }
        } else if row.login == .signedIn {
            resets(panelRow, theme)
        } else if row.login != .notMonitored {
            // Not monitored is what the switch beside it says.
            login(row.login)
        }
    }

    /// When the plan renews or ends, or the sign-in to claude.ai where only that session knows it.
    @ViewBuilder
    private func renewalItem(_ row: BrimAccountsTable.Row, now: Date) -> some View {
        switch row.renewal {
        case .known:
            if let line = Self.renewalHelp(row.renewal, now: now).split(separator: "\n").first { Text(verbatim: String(line)) }
        case .connect:
            Button(L("Renewal date") + "…") { actions.connectClaudeWeb?(row.id) }
                .disabled(actions.connectClaudeWeb == nil)
        case .differentAccount:
            Button(L("Renewal date") + " · " + L("Other account") + "…") { actions.connectClaudeWeb?(row.id) }
                .disabled(actions.connectClaudeWeb == nil)
        case nil:
            EmptyView()
        }
    }

    private static func shortDate(_ date: Date, now: Date) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: AppLocale.identifier)
        let sameYear = Calendar.current.component(.year, from: date) == Calendar.current.component(.year, from: now)
        format.setLocalizedDateFormatFromTemplate(sameYear ? "dMMM" : "dMMMyy")
        return format.string(from: date)
    }

    private static func renewalHelp(_ renewal: BrimAccountsTable.Renewal?, now: Date) -> String {
        switch renewal {
        case .known(let r):
            let full = DateFormatter()
            full.locale = Locale(identifier: AppLocale.identifier)
            full.dateStyle = .long
            var lines: [String] = []
            if let ends = r.accessEnds(now: now) {
                lines.append(String(format: L("Cancelled, access ends on %@"), full.string(from: ends)))
            } else if let next = r.nextRenewal(now: now) {
                lines.append(String(format: L("Renews on %@"), full.string(from: next)))
            }
            switch r.interval {
            case .monthly: lines.append(L("Billed monthly"))
            case .yearly: lines.append(L("Billed yearly"))
            case nil: break
            }
            lines.append(String(format: L("Last checked %@"), full.string(from: r.checkedAt)))
            return lines.joined(separator: "\n")
        case .connect:
            return L("Only claude.ai knows when this plan renews. Sign in once inside UsageBar to show it here.")
        case .differentAccount:
            return L("The claude.ai login is a different account. Sign in with this account's email.")
        case nil:
            return ""
        }
    }

    /// The panel shows a reset line only when there is a reset left; here every account says
    /// where it stands, and an unknown count says why (the full reason on hover).
    private func resets(_ row: BrimPanelModel.Row?, _ theme: BrimTheme) -> some View {
        let words = BrimPanelText(localize: L)
        let help = row.flatMap { r in r.resetCredits.flatMap { words.resetSummary($0) } ?? r.resetUnknown.map(words.unknown) }
        return Text(row.map(words.accountStatus) ?? "—")
            .font(.system(size: 12))
            .foregroundStyle(row?.hasNoResetCredits == true || row?.resetUnknown != nil ? theme.text2 : theme.text)
            .lineLimit(1).fixedSize()
            .help(help ?? "")
    }

    private func login(_ login: BrimAccountsTable.Login) -> BrimStatusLabel {
        switch login {
        case .signedIn: BrimStatusLabel(text: L("Signed in"), tone: .good)
        case .needsSignIn: BrimStatusLabel(text: L("Sign-in needed"), tone: .critical)
        case .heldOver: BrimStatusLabel(text: L("Held over"), tone: .warn)
        case .error: BrimStatusLabel(text: L("Read error"), tone: .warn)
        case .notMonitored: BrimStatusLabel(text: L("Not monitored"), tone: .outline)
        case .reading: BrimStatusLabel(text: L("Reading…"), tone: .neutral)
        }
    }
}

enum BrimProviderName {
    static func of(_ id: String) -> String {
        switch id {
        case "claude": "Claude"
        case "codex": "Codex"
        case "elevenlabs": "ElevenLabs"
        default: id.capitalized
        }
    }
}

// MARK: - Integrations

/// Settings > Advanced: what UsageBar installs into the terminal tools, as one row with one button.
/// The pieces are under it for whoever wants to pick; nobody has to know their names to use them.
struct BrimIntegrationsGroup: View {
    let report: BrimIntegrationsReport?
    /// What the disk holds after an install or a removal.
    var onChange: (BrimIntegrationsReport) -> Void = { _ in }
    @State private var expanded = false
    private var store: IntegrationsStore { .shared }
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = BrimTheme.glass(scheme)
        VStack(alignment: .leading, spacing: 8) {
            if !BuildVariant.ownsIntegrations {
                BrimLiveModeNote(text: IntegrationsStore.buildFolderMessage)
            }
            if let error = store.lastError {
                Text(error).font(.system(size: 12)).foregroundStyle(UsageBarColor.warning)
            }
            BrimSettingsGroup(L("Integrations")) {
                summary(report, theme)
                if expanded, let report {
                    BrimSettingsDivider()
                    // Two to a line. An odd one out leaves its line to the note, not to a hole.
                    let lines = stride(from: 0, to: report.rows.count, by: 2).map {
                        Array(report.rows[$0..<min($0 + 2, report.rows.count)])
                    }
                    ForEach(lines.indices, id: \.self) { index in
                        if index > 0 { BrimSettingsDivider() }
                        HStack(spacing: 0) {
                            integrationRow(lines[index][0], theme)
                            theme.hairline.frame(width: 1)
                            if lines[index].count > 1 { integrationRow(lines[index][1], theme) } else { note(theme) }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    if report.rows.count.isMultiple(of: 2) {
                        BrimSettingsDivider()
                        note(theme)
                    }
                }
            }
        }
    }

    private func summary(_ report: BrimIntegrationsReport?, _ theme: BrimTheme) -> some View {
        let missing = report?.rows.filter { $0.status != .installed } ?? []
        return BrimSettingsRow(title: L("Terminal, Claude Code and Codex"),
                               subtitle: L("Best account at launch, handoff, usage under the prompt and the /usagebar command.")) {
            HStack(spacing: 12) {
                if let report {
                    if missing.isEmpty {
                        BrimStatusLabel(text: L("Installed"), tone: .good)
                    } else {
                        if missing.count < report.rows.count {
                            BrimStatusLabel(text: String(format: L("%1$d of %2$d installed"),
                                                         report.rows.count - missing.count, report.rows.count),
                                            tone: .warn)
                        }
                        Button(L("Install all")) { perform(missing.map(\.kind), removing: false) }
                            .buttonStyle(BrimSettingsButtonStyle())
                            .disabled(installsBlocked)
                    }
                    Button(expanded ? L("Hide details") : L("Details")) { expanded.toggle() }
                        .buttonStyle(BrimSettingsButtonStyle())
                } else {
                    Text(L("Checking…")).font(.system(size: 12)).foregroundStyle(theme.text2)
                }
            }
        }
    }

    private var installsBlocked: Bool {
        !BrimFeatures.integrationInstall || !BuildVariant.ownsIntegrations || store.cliElevationTask != nil
    }

    private func note(_ theme: BrimTheme) -> some View {
        Text(L("Existing settings of yours are preserved when you install."))
            .font(.system(size: 11)).foregroundStyle(theme.text2)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func integrationRow(_ row: BrimIntegrationsReport.Row, _ theme: BrimTheme) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Self.title(row.kind)).font(.system(size: 13, weight: .medium)).foregroundStyle(theme.text)
                Text(Self.detail(row.kind)).font(.system(size: 11)).foregroundStyle(theme.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .help(row.location)
            Group {
                if row.status == .installed || hasReceipt(row.kind) {
                    Self.status(row.status)
                    Menu {
                        Button(L(row.status == .installed ? "Reinstall" : "Install")) { perform([row.kind], removing: false) }
                        Button(L("Remove")) { perform([row.kind], removing: true) }
                    } label: {
                        Image(systemName: "ellipsis").font(.system(size: 12, weight: .semibold)).foregroundStyle(theme.text2)
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel(String(format: L("Actions for %@"), Self.title(row.kind)))
                } else {
                    if row.status == .unreadable { Self.status(row.status) }
                    Button(L("Install")) { perform([row.kind], removing: false) }
                        .buttonStyle(BrimSettingsButtonStyle())
                }
            }
            .disabled(installsBlocked)
        }
        .padding(.horizontal, 12).padding(.vertical, 8).frame(minHeight: 46)
        .frame(maxWidth: .infinity)
    }

    private func hasReceipt(_ kind: BrimIntegrationsReport.Kind) -> Bool {
        switch kind {
        case .cli: return store.cliToolStatus.offersRemoval
        case .mcp: return store.skillStatus.offersRemoval
        case .statusLine: return store.statusLineStatus.offersRemoval
        case .hooks: return [store.agentHookStatus, store.knockHookStatus, store.notificationHookStatus].contains { $0.offersRemoval }
        case .codex: return store.codexSessionHookStatus.offersRemoval
        case .shims: return IntegrationsStore.Shim.allCases.contains { store.shimStatus($0).offersRemoval }
        case .antigravity: return false
        }
    }

    /// One after another, stopping at the first that fails. The command line tool leads and takes the
    /// rest with it: they register its link, which may have to wait for an administrator's password.
    private func perform(_ kinds: [BrimIntegrationsReport.Kind], removing: Bool) {
        if !removing, kinds.count > 1, kinds.contains(.cli) {
            store.installCLITool(followedBy: kinds.filter { $0 != .cli }.flatMap { actions($0, removing: false) })
        } else {
            for action in kinds.flatMap({ actions($0, removing: removing) }) {
                action()
                if store.lastError != nil { break }
            }
        }
        Task {
            if let task = store.cliElevationTask { await task.value }
            refreshReport()
        }
    }

    private func actions(_ kind: BrimIntegrationsReport.Kind, removing: Bool) -> [() -> Void] {
        switch kind {
        case .cli: return [removing ? store.removeCLITool : { store.installCLITool() }]
        case .mcp: return [removing ? store.removeSkill : store.installSkill]
        case .statusLine: return [removing ? store.removeStatusLine : store.installStatusLine]
        case .hooks:
            // The subagent-count hooks fed only the session cards, which are gone: they are no longer
            // installed, and Remove still takes away any an earlier version left.
            return removing
                ? [store.removeAgentHooks, store.removeKnockHooks, store.removeNotificationHook]
                : [store.installKnockHooks, store.installNotificationHook]
        case .codex: return [removing ? store.removeCodexSessionHooks : store.installCodexSessionHooks]
        case .shims:
            return IntegrationsStore.Shim.allCases.map { shim in
                { removing ? store.removeShim(shim) : store.installShim(shim) }
            }
        case .antigravity:
            return [removing ? store.removeAntigravityStatusLine : store.installAntigravityStatusLine]
        }
    }

    private func refreshReport() {
        Task {
            onChange(await Task.detached(priority: .userInitiated) {
                let home = FileManager.default.homeDirectoryForCurrentUser
                let folders = accountWatchRoots(home: home)
                return BrimIntegrationsReport.detect(home: home,
                    claudeHomes: folders.filter { !$0.lastPathComponent.hasPrefix(".codex") },
                    codexHomes: folders.filter { $0.lastPathComponent.hasPrefix(".codex") }, probe: .live,
                    antigravity: GeminiProvider.isAdded())
            }.value)
        }
    }

    static func title(_ kind: BrimIntegrationsReport.Kind) -> String {
        switch kind {
        case .cli: L("usagebar command line tool")
        case .mcp: L("MCP, skill and command")
        case .statusLine: L("Claude Code statusline")
        case .hooks: L("Claude Code hooks")
        case .codex: L("Codex")
        case .shims: L("CLI shims")
        case .antigravity: L("Antigravity status line")
        }
    }

    static func detail(_ kind: BrimIntegrationsReport.Kind) -> String {
        switch kind {
        case .cli: L("status, pick and handoff from any shell")
        case .mcp: L("usagebar-quota skill and /usagebar command")
        case .statusLine: L("Usage under the Claude Code prompt")
        case .hooks: L("Session start and limit events for handoff")
        case .codex: L("Session events and handoff for Codex CLI")
        case .shims: L("claude and codex start on the best account")
        case .antigravity: L("Gemini plan name on the account")
        }
    }

    static func status(_ status: BrimIntegrationsReport.Status) -> BrimStatusLabel {
        switch status {
        case .installed: BrimStatusLabel(text: L("Installed"), tone: .good)
        case .notInstalled: BrimStatusLabel(text: L("Not installed"), tone: .outline)
        case .unreadable: BrimStatusLabel(text: L("Couldn't read"), tone: .warn)
        }
    }
}

import SwiftUI

// MARK: - Accounts

/// The account list as the snapshot names it, plus profile folders found on disk. Add, rename,
/// sign in again, monitor and remove run their own flows, each started by the user.
struct BrimAccountsPane: View {
    @AppStorage("brimDisplayMode") private var creditDisplayMode = "remaining"
    let data: BrimSettingsData
    var actions = BrimSettingsActions()
    @Environment(\.colorScheme) private var scheme

    /// Name | Plan | Account (address over profile folder) | Login | Resets | Monitor | actions.
    private enum Column {
        // Narrowed so the address column fits a typical email whole (880pt window).
        static let name: CGFloat = 92
        static let plan: CGFloat = 84
        static let credit: CGFloat = 104
        static let login: CGFloat = 106
        static let resets: CGFloat = 116
        static let monitor: CGFloat = 52
        static let actions: CGFloat = 32
    }

    var body: some View {
        let theme = BrimTheme.of(scheme)
        let table = data.accounts
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 12) {
                Text(String(format: L("%d accounts"), table.count))
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(theme.text)
                    .frame(height: 24)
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
                (Text(L("Found but not monitored:")).foregroundColor(theme.text2) + Text(verbatim: " ")
                    + Text(verbatim: table.untracked.joined(separator: ", ")).font(.system(size: 12, design: .monospaced)))
                    .font(.system(size: 12)).foregroundStyle(theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .background(theme.surface2, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(theme.hairline))
            }
            BrimSettingsCard {
                header(theme)
                if table.groups.isEmpty {
                    BrimSettingsDivider()
                    Text(emptyText).font(.system(size: 12)).foregroundStyle(theme.text2)
                        .padding(.horizontal, 12).padding(.vertical, 14)
                }
                ForEach(table.groups) { group in
                    BrimSettingsDivider()
                    groupHeader(group, theme)
                    ForEach(group.rows) { row in
                        BrimSettingsDivider()
                        accountRow(row, theme)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(L("Smart opens each new session on the account with the most quota left. Manual always uses the account you pick. Off leaves the choice to you."))
                Text(L("UsageBar signs in, renames or removes an account only when you ask. Removing moves the profile folder to the Trash."))
            }
            .font(.system(size: 12)).foregroundStyle(theme.text2)
            .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
        }
        .brimSettingsPage()
    }

    /// The provider's name, and where its new sessions start: the mode, and with Manual the account
    /// (`LaunchPolicyStore`, which the `usagebar` command reads).
    private func groupHeader(_ group: BrimAccountsTable.Group, _ theme: BrimTheme) -> some View {
        let policy = LaunchPolicyStore.shared
        return HStack(spacing: 8) {
            Text(verbatim: BrimProviderName.of(group.id))
                .font(.system(size: 12, weight: .medium)).foregroundStyle(theme.text2)
            Spacer(minLength: 8)
            if group.id == "gemini" {
                // Antigravity keeps one Google login per Mac (GeminiProvider.swift), so there is
                // nothing to route between.
                Text(L("One Google sign-in per Mac"))
                    .font(.system(size: 11)).foregroundStyle(theme.text2).lineLimit(1)
            } else {
                Text(L("New sessions")).font(.system(size: 11)).foregroundStyle(theme.text2).lineLimit(1)
                if policy.mode(group.id) == .manual {
                    Picker("", selection: Binding(
                        get: { policy.policy(group.id).pinnedAccountID ?? "" },
                        set: { if !$0.isEmpty { actions.pin(group.id, $0) } })) {
                        if policy.policy(group.id).pinnedAccountID == nil { Text(L("Choose an account")).tag("") }
                        ForEach(group.rows.filter(\.monitored)) { Text(verbatim: $0.name).tag($0.id) }
                    }
                    .labelsHidden().controlSize(.small).fixedSize()
                    .accessibilityLabel(L("Account for new sessions"))
                }
                BrimSegmented(options: [(LaunchPolicyStore.Mode.auto, L("Smart")), (.manual, L("Manual")), (.off, L("Off"))],
                              selection: Binding(get: { policy.mode(group.id) },
                                                 set: { actions.setMode(group.id, $0) }))
            }
        }
        .padding(.horizontal, 12).frame(height: 38)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.surface2)
    }

    private var emptyText: String {
        data.panel.banner == .unavailable ? L("Usage data unavailable.") : L("No accounts yet.")
    }

    private func header(_ theme: BrimTheme) -> some View {
        HStack(spacing: 12) {
            BrimColumnHeader(text: L("Name")).frame(width: Column.name, alignment: .leading)
            BrimColumnHeader(text: L("Plan")).frame(width: Column.plan, alignment: .leading)
            BrimColumnHeader(text: L("Account")).frame(maxWidth: .infinity, alignment: .leading)
            BrimColumnHeader(text: L("Login")).frame(width: Column.login, alignment: .leading)
            BrimColumnHeader(text: L("Reset credits")).frame(width: Column.resets, alignment: .leading)
            BrimColumnHeader(text: L("Credit")).frame(width: Column.credit, alignment: .center)
            BrimColumnHeader(text: L("Monitor")).frame(width: Column.monitor, alignment: .center)
            Color.clear.frame(width: Column.actions)
        }
        .padding(.horizontal, 12).frame(height: 32)
    }

    private func accountRow(_ row: BrimAccountsTable.Row, _ theme: BrimTheme) -> some View {
        let panelRow = data.panel.groups.flatMap(\.rows).first { $0.id == row.id }
        let credit = panelRow?.credit
        return HStack(spacing: 12) {
            HStack(spacing: 6) {
                BrimProviderMark(provider: row.provider)
                Text(verbatim: row.name).font(.system(size: 13, weight: .medium)).foregroundStyle(theme.text)
                    .lineLimit(1).truncationMode(.middle)
            }.frame(width: Column.name, alignment: .leading)
            planCell(row, theme).frame(width: Column.plan, alignment: .leading)
            // The address first (which login this is), the profile folder under it; the folder
            // alone when the account has not named itself yet.
            VStack(alignment: .leading, spacing: 1) {
                if let email = row.email {
                    Text(verbatim: email).font(.system(size: 12)).foregroundStyle(theme.text)
                        .lineLimit(1).truncationMode(.middle)
                }
                Text(verbatim: row.folder)
                    .font(.system(size: row.email == nil ? 12 : 10.5, design: .monospaced))
                    .foregroundStyle(theme.text2)
                    .lineLimit(1).truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .help([row.email, row.folder].compactMap { $0 }.joined(separator: "\n"))
            VStack(alignment: .leading, spacing: 2) {
                if let panelRow, panelRow.needsSignIn {
                    // The verdict LoginStatusStore holds, not a guess from the error's wording
                    // (which is translated, so the keyword match in `login(_:)` misses it).
                    login(.needsSignIn)
                    Button(panelRow.signingIn ? L("Signing in…") : L("Sign in again")) { actions.signIn?(row.id) }
                        .controlSize(.mini)
                        .disabled(actions.signIn == nil || panelRow.signingIn)
                } else if let panelRow, panelRow.refreshFailed {
                    Text(panelRow.refreshFailureTitle).font(.system(size: 11)).foregroundStyle(theme.text2)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    if let reading = panelRow.refreshReading {
                        Text(reading).font(.system(size: 10)).foregroundStyle(theme.text2)
                            .lineLimit(1).minimumScaleFactor(0.7)
                    }
                } else { login(row.login) }
            }.frame(width: Column.login, alignment: .leading)
                .help(panelRow?.refreshFailed == true
                      ? [panelRow?.refreshReading.map { String(format: L("Could not refresh · %@ data"), $0) }, panelRow?.refreshProblem].compactMap { $0 }.joined(separator: "\n\n")
                      : "")
            resets(row.id, theme).frame(width: Column.resets, alignment: .leading)
            Text(credit?.tableText(
                used: creditDisplayMode == "used",
                format: BrimPanelModel.Format(locale: Locale(identifier: AppLocale.identifier)), localize: L) ?? "–")
                .font(.system(size: 11)).monospacedDigit().foregroundStyle(credit?.spendLimitReached == true ? theme.warn : theme.text2)
                .lineLimit(1).minimumScaleFactor(0.85).frame(width: Column.credit, alignment: .center)
                .opacity(panelRow?.heldOver == true || panelRow?.creditHeldOver == true ? 0.48 : 1)
            // The switch is UsageBar's own setting (its defaults only).
            Toggle("", isOn: Binding(get: { row.monitored },
                                     set: { on in actions.setMonitored?(row.id, on) }))
                .toggleStyle(.switch).labelsHidden().controlSize(.small)
                .tint(theme.accent)
                .disabled(actions.setMonitored == nil)
                .frame(width: Column.monitor)
            Menu {
                Button(L("Reveal profile in Finder")) { actions.revealFolder(row.folder) }
                Divider()
                // Renaming, signing in and removing write to the account or UsageBar's list: each
                // its own flow behind a confirmation.
                Button(L("Rename")) { actions.rename?(row.id) }.disabled(actions.rename == nil)
                Button(L("Sign in again")) { actions.signIn?(row.id) }.disabled(actions.signIn == nil)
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
            .frame(width: Column.actions)
            .accessibilityLabel(String(format: L("Actions for %@"), row.name))
        }
        .padding(.horizontal, 12).frame(height: 42)
    }

    /// The plan's name, and under it when it renews ("8 Dec"), when a cancelled plan ends, or a
    /// link to sign in to claude.ai where only that session knows the date. The rest on hover.
    @ViewBuilder
    private func planCell(_ row: BrimAccountsTable.Row, _ theme: BrimTheme) -> some View {
        let now = Date()
        VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: row.plan ?? "—").font(.system(size: 13)).foregroundStyle(theme.text2).lineLimit(1)
                .help(row.plan ?? "")
            switch row.renewal {
            case .known(let renewal):
                if let ends = renewal.accessEnds(now: now) {
                    Text(String(format: L("Ends %@"), Self.shortDate(ends, now: now)))
                        .font(.system(size: 10.5)).monospacedDigit().foregroundStyle(theme.warn).lineLimit(1)
                } else if let next = renewal.nextRenewal(now: now) {
                    Text(verbatim: Self.shortDate(next, now: now))
                        .font(.system(size: 10.5)).monospacedDigit().foregroundStyle(theme.text2).lineLimit(1)
                }
            case .connect:
                Button(L("Renewal date")) { actions.connectClaudeWeb?(row.id) }
                    .buttonStyle(.link).font(.system(size: 10.5)).lineLimit(1)
                    .disabled(actions.connectClaudeWeb == nil)
            case .differentAccount:
                Button(L("Other account")) { actions.connectClaudeWeb?(row.id) }
                    .buttonStyle(.link).font(.system(size: 10.5)).foregroundStyle(theme.warn).lineLimit(1)
                    .disabled(actions.connectClaudeWeb == nil)
            case nil:
                EmptyView()
            }
        }
        .help(Self.renewalHelp(row.renewal, now: now))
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
    private func resets(_ id: String, _ theme: BrimTheme) -> some View {
        let words = BrimPanelText(localize: L)
        let row = data.panel.groups.flatMap(\.rows).first { $0.id == id }
        let help = row.flatMap { r in r.resetCredits.flatMap { words.resetSummary($0) } ?? r.resetUnknown.map(words.unknown) }
        return Text(row.map(words.accountStatus) ?? "—")
            .font(.system(size: 12))
            .foregroundStyle(row?.hasNoResetCredits == true || row?.resetUnknown != nil ? theme.text2 : theme.text)
            .fixedSize(horizontal: false, vertical: true)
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
        default: id.capitalized
        }
    }
}

// MARK: - Integrations

/// Settings > Advanced: each piece UsageBar installs, with its state and one button.
struct BrimIntegrationsGroup: View {
    let report: BrimIntegrationsReport?
    @State private var refreshedReport: BrimIntegrationsReport?
    private var store: IntegrationsStore { .shared }
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = BrimTheme.of(scheme)
        VStack(alignment: .leading, spacing: 8) {
            if !BuildVariant.ownsIntegrations {
                BrimLiveModeNote(text: IntegrationsStore.buildFolderMessage)
            }
            if let error = store.lastError {
                Text(error).font(.system(size: 12)).foregroundStyle(UsageBarColor.warning)
            }
            BrimSettingsGroup(L("Integrations")) {
                if let report = refreshedReport ?? report {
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
                } else {
                    Text(L("Checking…")).font(.system(size: 12)).foregroundStyle(theme.text2)
                        .padding(.horizontal, 12).padding(.vertical, 14)
                }
            }
        }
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
                        Button(L(row.status == .installed ? "Reinstall" : "Install")) { perform(row.kind, removing: false) }
                        Button(L("Remove")) { perform(row.kind, removing: true) }
                    } label: {
                        Image(systemName: "ellipsis").font(.system(size: 12, weight: .semibold)).foregroundStyle(theme.text2)
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel(String(format: L("Actions for %@"), Self.title(row.kind)))
                } else {
                    if row.status == .unreadable { Self.status(row.status) }
                    Button(L("Install")) { perform(row.kind, removing: false) }
                        .buttonStyle(BrimSettingsButtonStyle())
                }
            }
            .disabled(!BrimFeatures.integrationInstall || !BuildVariant.ownsIntegrations
                      || store.cliElevationTask != nil)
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

    private func perform(_ kind: BrimIntegrationsReport.Kind, removing: Bool) {
        let actions: [() -> Void]
        switch kind {
        case .cli: actions = [removing ? store.removeCLITool : { store.installCLITool() }]
        case .mcp: actions = [removing ? store.removeSkill : store.installSkill]
        case .statusLine: actions = [removing ? store.removeStatusLine : store.installStatusLine]
        case .hooks:
            // The subagent-count hooks fed only the session cards, which are gone: they are no longer
            // installed, and Remove still takes away any an earlier version left.
            actions = removing
                ? [store.removeAgentHooks, store.removeKnockHooks, store.removeNotificationHook]
                : [store.installKnockHooks, store.installNotificationHook]
        case .codex: actions = [removing ? store.removeCodexSessionHooks : store.installCodexSessionHooks]
        case .shims:
            actions = IntegrationsStore.Shim.allCases.map { shim in
                { removing ? store.removeShim(shim) : store.installShim(shim) }
            }
        case .antigravity:
            actions = [removing ? store.removeAntigravityStatusLine : store.installAntigravityStatusLine]
        }
        for action in actions {
            action()
            if store.lastError != nil { break }
        }
        Task {
            if let task = store.cliElevationTask { await task.value }
            refreshReport()
        }
    }

    private func refreshReport() {
        Task {
            refreshedReport = await Task.detached(priority: .userInitiated) {
                let home = FileManager.default.homeDirectoryForCurrentUser
                let folders = accountWatchRoots(home: home)
                return BrimIntegrationsReport.detect(home: home,
                    claudeHomes: folders.filter { !$0.lastPathComponent.hasPrefix(".codex") },
                    codexHomes: folders.filter { $0.lastPathComponent.hasPrefix(".codex") }, probe: .live,
                    antigravity: GeminiProvider.isAdded())
            }.value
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

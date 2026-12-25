import AppKit
import SwiftUI

/// The page of the UsageBar settings window: the tab in front, laid out in whatever width the window
/// has. The window is SettingsWindowController's, and the tabs stand in its title row.
struct BrimSettingsView: View {
    let store: UsageStore
    @Bindable var settings: SettingsStore
    @Bindable var prefs: BrimSettingsPrefs
    var navigation = BrimSettingsNavigation.shared
    /// The name of the tab in front, now and on every change.
    var onTitle: (String) -> Void = { _ in }

    @State private var folders: [URL] = []
    @State private var integrations: BrimIntegrationsReport?
    /// Settings > Accounts' "Add account…" sheet .
    @State private var addingAccount = false
    @State private var changingKey = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let data = UIPerf.measure("settings.data") { makeData(now: Date()) }
        let tab = navigation.tab
        GeometryReader { window in
            let layout = BrimSettingsLayout(window: window.size.width, splits: tab.splits)
            ScrollView(.vertical) {
                BrimSettingsPane(tab: tab, data: data, bindings: bindings, actions: actions)
                    .environment(\.brimSettingsColumns, layout.columns)
                    .frame(width: layout.width, alignment: .topLeading)
                    .padding(.top, 8).padding(.bottom, BrimSettingsLayout.inset)
                    .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            // A legacy scroller takes width from the page and pushes it off centre; the fade at the
            // bottom edge says there is more.
            .scrollIndicators(.never)
            .mask { BrimSettingsEdge() }
            // Each tab starts at its top.
            .id(tab)
            .modifier(BrimSettingsWindowDrag())
        }
        .background { BrimTheme.glass(scheme).veil.ignoresSafeArea() }
        .onChange(of: tab.title, initial: true) { _, title in onTitle(title) }
        // A language switch rebuilds the tree so every label re-localizes (see SettingsView).
        .id(settings.languageOverride ?? "system")
        .task {
            consumeAddAccountRequest()
            await rescan()
        }
        .onReceive(NotificationCenter.default.publisher(for: SettingsWindowController.openAddAccountNotification)) { _ in
            consumeAddAccountRequest()
        }
        .sheet(isPresented: $addingAccount) {
            SettingsAddAccountView(
                flow: AddAccountStore.shared,
                fallbackCommand: { id in
                    SettingsAddAccountView.addAccountCommand(
                        id, homes: store.discoveredAccounts.filter { $0.providerID == id }.compactMap(\.launchHome))
                },
                fallbackNote: { CLIPathAdvice.fallbackNote($0, usageBarInstalled: false) },
                dismiss: {
                    addingAccount = false
                    // Adding Gemini lists Antigravity's status line under Integrations.
                    Task { await rescan() }
                })
        }
        .sheet(isPresented: $changingKey) { ElevenLabsChangeKeyView { changingKey = false } }
    }

    private var bindings: BrimSettingsBindings {
        BrimSettingsBindings(
            menuBarText: $prefs.menuBarText,
            appearance: $prefs.appearance,
            language: Binding(get: { settings.languageOverride ?? "" },
                              set: { settings.languageOverride = $0.isEmpty ? nil : $0 }),
            displayMode: $prefs.displayMode, menuSelection: $prefs.menuSelection,
            refreshIntervalMinutes: $settings.refreshIntervalMinutes)
    }

    private var actions: BrimSettingsActions {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return BrimSettingsActions(
            revealFolder: { folder in
                let path = folder.hasPrefix("~/") ? home.appendingPathComponent(String(folder.dropFirst(2))).path : folder
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
            },
            rescan: { Task { await rescan() } },
            integrationsChanged: { integrations = $0 },
            addAccount: addAccount,
            rename: { Self.rename($0, store: store) },
            signIn: { RenewLoginStore.shared.renew(accountID: $0) },
            setMonitored: { store.setMonitored($0, $1) },
            remove: { Self.remove($0, store: store) },
            clearCodexAttempt: { Self.clearCodexAttempt($0, store: store) },
            connectClaudeWeb: { id in
                guard let account = store.discoveredAccounts.first(where: { $0.id == id }) else { return }
                ConsoleSignInWindowController.claudeWeb.show(accountID: id) {
                    Task { await SubscriptionStore.shared.didConnectClaude(account: account) }
                }
            },
            switchAccount: { _ in RenewLoginStore.shared.switchAntigravityAccount() },
            changeKey: { changingKey = true },
            setMode: { provider, mode in setMode(provider, mode) },
            pin: { provider, id in pin(provider, id) })
    }

    /// Manual needs an account, so choosing it keeps the one picked before or takes the provider's
    /// best one now, and the picker beside the switch changes it.
    private func setMode(_ provider: String, _ mode: LaunchPolicyStore.Mode) {
        let policy = LaunchPolicyStore.shared
        policy.setMode(provider, mode)
        guard mode == .manual, policy.policy(provider).pinnedAccountID == nil else { return }
        let rows = BrimPanelHost.model(store: store).groups.first { $0.id == provider }?.rows ?? []
        if let first = rows.first(where: \.isBest) ?? rows.first { pin(provider, first.id) }
    }

    private func pin(_ provider: String, _ id: String) {
        LaunchPolicyStore.shared.pin(provider, accountID: id,
                                     home: store.discoveredAccounts.first { $0.id == id }?.launchableHome)
    }

    private func consumeAddAccountRequest() {
        guard SettingsWindowController.pendingAddAccount else { return }
        SettingsWindowController.pendingAddAccount = false
        navigation.tab = .accounts
        addAccount()
    }

    private func addAccount() {
        store.ensureDiscovered()
        AddAccountStore.shared.beginEntry(providerID: AddAccountStore.shared.providerID)
        addingAccount = true
    }

    /// Forgets UsageBar's record of an open Codex reset attempt left by an earlier login, after a
    /// confirmation. Sends nothing to the provider.
    @MainActor
    static func clearCodexAttempt(_ id: String, store: UsageStore) {
        guard let account = store.discoveredAccounts.first(where: { $0.id == id }),
              let home = account.launchableHome else { return }
        let coordinator = CodexConsumeCoordinator.shared
        guard coordinator.strandedAttempt(home: home, current: CodexIdentityBook.shared.identity(home: home)) != nil
        else { return }
        let label = SettingsStore.shared.displayLabel(accountID: id, fallback: account.label)
        guard CentredAlert.confirmWithCancelDefault(
            title: "\(label) · \(L("Clear pending Codex reset attempt"))",
            body: L("An earlier login left a reset attempt whose answer never came. UsageBar forgets its own record of it; nothing is sent to Codex. If that reset went through, it stays spent."),
            confirmTitle: L("Clear")) else { return }
        // Re-checked after the dialog: the attempt may have settled or the login changed back.
        guard coordinator.clearStranded(home: home, current: CodexIdentityBook.shared.identity(home: home)) else { return }
        CodexAutoRedeemStore.shared.forgetUncertain(accountID: id)
    }

    /// The account's name in UsageBar only (its defaults), never in a provider file.
    @MainActor
    static func rename(_ id: String, store: UsageStore) {
        let settings = SettingsStore.shared
        let fallback = store.discoveredAccounts.first { $0.id == id }?.label ?? id
        let alert = NSAlert()
        alert.messageText = L("Rename")
        alert.informativeText = L("Shown in UsageBar only. Leave empty for the provider's name.")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = settings.accountLabels[id] ?? ""
        field.placeholderString = fallback
        alert.accessoryView = field
        alert.addButton(withTitle: L("Save"))
        alert.addButton(withTitle: L("Cancel"))
        alert.window.initialFirstResponder = field
        guard CentredAlert.run(alert) == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespaces)
        if name.isEmpty { settings.accountLabels[id] = nil } else { settings.accountLabels[id] = name }
        store.relabel(id)
    }

    /// The confirmed removal: the profile folder goes to the Trash.
    @MainActor
    static func remove(_ id: String, store: UsageStore) {
        guard let account = store.discoveredAccounts.first(where: { $0.id == id }) else { return }
        let label = SettingsStore.shared.displayLabel(accountID: id, fallback: account.label)
        // Gemini has no folder of its own: removing it stops UsageBar reading it, and the
        // Antigravity login stays where the CLI keeps it.
        if account.providerID == GeminiProvider.providerID {
            guard CentredAlert.confirmWithCancelDefault(
                title: "\(label) · \(L("Remove account"))",
                body: L("UsageBar stops reading Gemini. Your Antigravity sign-in stays as it is."),
                confirmTitle: L("Remove")) else { return }
            SettingsStore.shared.setEnabled(GeminiProvider.providerID, false)
            store.withdraw(id)
            Task { await FlowCreditsStore.shared.disconnect() }
            Task { await store.refresh(userInitiated: true, scope: RefreshScope(accounts: [id])) }
            return
        }
        if account.providerID == ElevenLabsProvider.providerID {
            guard !DemoUsage.isActive else { return }
            guard CentredAlert.confirmWithCancelDefault(
                title: "\(label) · \(L("Remove account"))",
                body: L("UsageBar deletes the API key from your keychain and stops reading ElevenLabs. The key itself stays valid until you delete it at ElevenLabs."),
                confirmTitle: L("Remove")) else { return }
            guard ElevenLabsKeychain().delete() else {
                CentredAlert.notice(title: "\(label) · \(L("Remove account"))",
                                    body: L("The key could not be deleted from Keychain. Unlock your login keychain and try again."))
                return
            }
            SettingsStore.shared.setEnabled(ElevenLabsProvider.providerID, false)
            store.forgetAccount(id)
            Task { await store.refresh(userInitiated: true, scope: RefreshScope(accounts: [id])) }
            return
        }
        guard let home = account.launchHome else { return }
        guard accountHomeIsRemovable(providerID: account.providerID, home: home, fresh: true) else {
            CentredAlert.notice(title: "\(label) · \(L("Remove account"))",
                                body: L("The main profile folder can't be removed."))
            return
        }
        RemoveAccountAction.present(accountID: id, providerID: account.providerID, label: label, home: home)
    }

    @MainActor
    private func makeData(now: Date) -> BrimSettingsData {
        let panel = BrimPanelHost.model(store: store, now: now)
        let home = FileManager.default.homeDirectoryForCurrentUser
        let snapshot = store.publishedSnapshot
        let format = BrimPanelHost.format
        // Every discovered account is listed, the switched-off ones too (Monitor).
        let discovered = store.discoveredAccounts.map {
            BrimAccountsTable.Discovered(id: $0.id, provider: $0.providerID,
                                         label: settings.displayLabel(accountID: $0.id, fallback: $0.label),
                                         home: $0.launchHome)
        }
        let strandedCodexAttempts = Set(store.discoveredAccounts.compactMap { account -> String? in
            guard account.providerID == "codex", let home = account.launchableHome,
                  CodexConsumeCoordinator.shared.strandedAttempt(
                      home: home, current: CodexIdentityBook.shared.identity(home: home)) != nil else { return nil }
            return account.id
        })
        // The disk was asked in `rescan`: this runs on every redraw, on the main thread.
        var accounts = BrimAccountsTable.make(snapshot: snapshot, folders: folders, home: home, probe: .answered,
                                              discovered: discovered, disabled: settings.disabledAccounts,
                                              strandedCodexAttempts: strandedCodexAttempts)
        // The same chain the panel's hover asks (probe, this round's poll, then memory), so a
        // switched-off account keeps its address here too.
        let polled = Dictionary(store.accounts.map { ($0.id, $0.accountEmail) }, uniquingKeysWith: { a, _ in a })
        accounts.fillEmails { id in
            LoginStatusStore.shared.identityEmail(accountID: id, polled: polled[id] ?? nil)
        }
        let subscriptions = SubscriptionStore.shared
        let claudeIDs = Set(store.discoveredAccounts.filter { $0.providerID == ClaudeAccounts.providerID }.map(\.id))
        accounts.fillRenewals { id in
            if let renewal = subscriptions.renewals[id] { return .known(renewal) }
            guard claudeIDs.contains(id) else { return nil }
            if !subscriptions.isConnectedToClaudeWeb(id) { return .connect }
            switch subscriptions.statuses[id] {
            case .differentAccount: return .differentAccount
            case .notConnected: return .connect
            default: return nil
            }
        }
        return BrimSettingsData(
            panel: panel, snapshot: snapshot, now: now, format: format,
            accounts: accounts,
            integrations: integrations,
            version: Self.version)
    }

    /// Lists the profile folders and checks the integrations off the main thread. Names and reads
    /// only; nothing is written.
    @MainActor
    private func rescan() async {
        let result = await Task.detached(priority: .utility) { () -> ([URL], BrimIntegrationsReport) in
            let home = FileManager.default.homeDirectoryForCurrentUser
            let folders = accountWatchRoots(home: home)
            let claude = folders.filter { !$0.lastPathComponent.hasPrefix(".codex") }
            let codex = folders.filter { $0.lastPathComponent.hasPrefix(".codex") }
            let accounts = folders.filter { BrimAccountsTable.looksLikeAccount($0, probe: .live) }
            return (accounts, BrimIntegrationsReport.detect(home: home, claudeHomes: claude, codexHomes: codex,
                                                           probe: .live, antigravity: GeminiProvider.isAdded()))
        }.value
        folders = result.0
        integrations = result.1
    }

    static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String
        return build.map { "\(short) (\($0))" } ?? short
    }
}

/// Any empty spot of the page moves the window. The scroll view takes the mouse, so the window's own
/// background dragging never sees it. On macOS 14 the title row moves the window.
private struct BrimSettingsWindowDrag: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.contentShape(.rect).gesture(WindowDragGesture())
        } else {
            content
        }
    }
}

/// What scrolls past the page's edges fades instead of being cut.
private struct BrimSettingsEdge: View {
    var body: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 8)
            Color.black
            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 20)
        }
    }
}

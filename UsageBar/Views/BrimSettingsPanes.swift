import AppKit
import SwiftUI

/// Everything a settings pane reads, gathered by the host (BrimSettingsView) or a fixture, so the
/// panes are plain views of data and render offscreen the same way they do in the window.
struct BrimSettingsData {
    var panel: BrimPanelModel
    var snapshot: UsageSnapshot?
    var now: Date
    var format = BrimPanelModel.Format()
    var accounts: BrimAccountsTable
    /// nil while the read-only scan is still running.
    var integrations: BrimIntegrationsReport?
    var version: String
}

/// The settings that work today, all UsageBar's own.
struct BrimSettingsBindings {
    var menuBarText: Binding<BrimMenuBarText>
    var appearance: Binding<BrimAppearance>
    /// "" follows the system.
    var language: Binding<String>
    var displayMode: Binding<DisplayMode> = .constant(.remaining)
    var menuSelection: Binding<BrimMenuSelection> = .constant(.init())
    var refreshIntervalMinutes: Binding<Int> = .constant(2)
}

struct BrimSettingsActions {
    var revealFolder: (String) -> Void = { _ in }
    var rescan: () -> Void = {}
    /// Settings > Advanced: what the disk holds after an install or a removal.
    var integrationsChanged: (BrimIntegrationsReport) -> Void = { _ in }
    // Settings > Accounts: each is a flow started by the user only.
    var addAccount: (() -> Void)?
    var rename: ((String) -> Void)?
    var signIn: ((String) -> Void)?
    var setMonitored: ((String, Bool) -> Void)?
    var remove: ((String) -> Void)?
    /// Codex: forget an earlier login's open reset attempt after a confirmation.
    var clearCodexAttempt: ((String) -> Void)?
    /// Claude: sign in to claude.ai inside UsageBar so the plan's renewal date can be read.
    var connectClaudeWeb: ((String) -> Void)?
    /// Gemini: sign out of `agy` and back in with another Google account, in Terminal.
    var switchAccount: ((String) -> Void)?
    /// ElevenLabs: enter another API key.
    var changeKey: (() -> Void)?
    /// Where new sessions of a provider start: its mode, and with Manual the account.
    var setMode: (_ provider: String, LaunchPolicyStore.Mode) -> Void = { _, _ in }
    var pin: (_ provider: String, _ account: String) -> Void = { _, _ in }
}

/// One pane by tab.
struct BrimSettingsPane: View {
    let tab: BrimSettingsTab
    let data: BrimSettingsData
    let bindings: BrimSettingsBindings
    var actions = BrimSettingsActions()

    var body: some View {
        switch tab {
        case .general: BrimGeneralPane(data: data, bindings: bindings, actions: actions)
        case .accounts: BrimAccountsPane(data: data, actions: actions)
        case .notifications: BrimNotificationsPane()
        case .advanced: BrimAdvancedPane(data: data, actions: actions)
        }
    }
}

// MARK: - General

struct BrimGeneralPane: View {
    let data: BrimSettingsData
    let bindings: BrimSettingsBindings
    var actions = BrimSettingsActions()
    @Environment(\.colorScheme) private var scheme
    @Environment(\.brimSettingsColumns) private var columns

    static let languages = ["en", "tr", "ja", "ko", "zh-Hans", "zh-Hant"]

    /// Each language in its own words ("Türkçe", "English"), from the system.
    static func languageName(_ code: String) -> String {
        let locale = Locale(identifier: code)
        return locale.localizedString(forIdentifier: code).map { $0.capitalized(with: locale) } ?? code
    }

    var body: some View {
        // The menu bar's group is the one that grows (the account table), so in two columns it has
        // one to itself.
        if columns == 2 {
            HStack(alignment: .top, spacing: BrimSettingsLayout.gap) {
                menuBar
                VStack(alignment: .leading, spacing: BrimSettingsLayout.gap) { display; app }
            }
        } else {
            VStack(alignment: .leading, spacing: BrimSettingsLayout.gap) { menuBar; display; app }
        }
    }

    private var menuBar: some View {
        BrimSettingsGroup(L("Menu bar")) {
            BrimSettingsRow(title: L("Content")) {
                BrimSegmented(options: [(BrimMenuBarText.glyph, L("Icon only")),
                                        (.percent, L("Tightest limit")),
                                        (.selected, L("Selected accounts"))],
                              selection: bindings.menuBarText)
            }
            if bindings.menuBarText.wrappedValue == .selected {
                BrimSettingsDivider()
                // The countdown it can show moves on its own; nothing else on the pane does.
                TimelineView(.periodic(from: .now, by: 30)) { _ in preview.padding(12) }
                BrimSettingsDivider()
                selectedAccounts
            }
        }
    }

    private var display: some View {
        BrimSettingsGroup(L("Display")) {
            BrimSettingsRow(title: L("Percentages")) {
                BrimSegmented(options: [(DisplayMode.remaining, L("Remaining")), (.used, L("Used"))],
                              selection: bindings.displayMode)
            }
            BrimSettingsDivider()
            BrimSettingsRow(title: L("Appearance")) {
                BrimSegmented(options: [(BrimAppearance.system, L("System")), (.light, L("Light")), (.dark, L("Dark"))],
                              selection: bindings.appearance)
            }
            BrimSettingsDivider()
            BrimSettingsRow(title: L("Language")) {
                Picker("", selection: bindings.language) {
                    Text(L("System")).tag("")
                    ForEach(Self.languages, id: \.self) { Text(verbatim: Self.languageName($0)).tag($0) }
                }
                .labelsHidden().fixedSize()
                .accessibilityLabel(L("Language"))
            }
        }
    }

    private var app: some View {
        BrimSettingsGroup(L("App")) {
            BrimLaunchAtLoginRow()
            BrimSettingsDivider()
            BrimHotKeyRow()
            BrimSettingsDivider()
            BrimSettingsRow(title: L("Refresh frequency")) {
                BrimSegmented(options: [(2, L("2 min")), (5, L("5 min")), (15, L("15 min")), (30, L("30 min"))],
                              selection: bindings.refreshIntervalMinutes)
            }
        }
    }

    private var selectedAccounts: some View {
        let theme = BrimTheme.glass(scheme)
        return VStack(alignment: .leading, spacing: 8) {
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    Text(L("Account")).frame(maxWidth: .infinity, alignment: .leading)
                    ForEach(BrimMenuSelection.Window.allCases, id: \.rawValue) { window in
                        Text(windowTitle(window)).frame(width: 54)
                    }
                }.font(.system(size: 11)).foregroundStyle(theme.text2)
                ForEach(data.panel.groups.flatMap(\.rows).filter { !$0.creditsOnly }) { row in
                    GridRow {
                        HStack(spacing: 5) {
                            BrimProviderMark(provider: row.provider, ink: theme.text)
                            Text(verbatim: row.name).lineLimit(1).truncationMode(.middle)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        ForEach(BrimMenuSelection.Window.allCases, id: \.rawValue) { window in
                            if window != .fable || row.model != nil || bindings.menuSelection.wrappedValue.contains(row.id, window) {
                                Toggle(row.name + " " + windowTitle(window), isOn: Binding(
                                    get: { bindings.menuSelection.wrappedValue.contains(row.id, window) },
                                    set: { bindings.menuSelection.wrappedValue.set(row.id, window, enabled: $0) }))
                                    .labelsHidden().toggleStyle(.checkbox).frame(width: 54)
                            } else { Color.clear.frame(width: 54, height: 16) }
                        }
                    }
                }
            }
            HStack(spacing: 16) {
                Toggle(L("Short account labels"), isOn: bindings.menuSelection.showLabels)
                Toggle(L("Window labels"), isOn: bindings.menuSelection.showWindowTags)
            }
            .toggleStyle(.checkbox)
        }.font(.system(size: 12)).tint(theme.accent).padding(12)
    }

    private func windowTitle(_ window: BrimMenuSelection.Window) -> String {
        switch window {
        case .fiveHour: L("5 hours")
        case .weekly: L("Weekly")
        case .fable: "Fable"
        }
    }

    // MARK: Preview

    private var preview: some View {
        let theme = BrimTheme.glass(scheme)
        let glyph = BrimMenuBarText.face(bindings.menuBarText.wrappedValue, model: data.panel,
                                         selection: bindings.menuSelection.wrappedValue,
                                         used: bindings.displayMode.wrappedValue == .used, format: data.format)
        let text = glyph.text
        let segments = bindings.menuSelection.wrappedValue.segments(
            rows: data.panel.groups.flatMap(\.rows), used: bindings.displayMode.wrappedValue == .used, format: data.format)
        let selected = !BrimMenuBarText.showsCup(bindings.menuBarText.wrappedValue, segments: segments)
        // A slice of the menu bar.
        return HStack(spacing: 4) {
            if selected {
                ViewThatFits(in: .horizontal) {
                    menuPreview(segments, vertical: false)
                    menuPreview(segments, vertical: true)
                }
            } else {
                let marks = BrimMenuBarText.accountMarks(data.panel)
                Image(nsImage: BrimCup.templateImage(marks.isEmpty ? [glyph] : marks)).renderingMode(.template)
                if bindings.menuBarText.wrappedValue != .selected, let text {
                    Text(verbatim: text).font(.system(size: 12)).monospacedDigit()
                }
            }
        }
        .foregroundStyle(theme.text)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: 30)
        .padding(.horizontal, 10)
        .background(theme.text.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityLabel(L("Preview"))
    }

    private func menuPreview(_ segments: [BrimMenuSelection.Segment], vertical: Bool) -> some View {
        let size = BrimMenuStrip.Size.all[0]
        let layout = vertical ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                              : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            ForEach(segments, id: \.id) { segment in
                HStack(spacing: 4) {
                    BrimProviderMark(provider: segment.provider, monochrome: true, size: size.mark,
                                     ink: BrimTheme.glass(scheme).text)
                    if let label = segment.label {
                        Text(verbatim: label).font(Font(size.font)).fixedSize()
                    }
                    let selection = bindings.menuSelection.wrappedValue
                    HStack(spacing: 5) {
                        ForEach(Array(segment.parts.enumerated()), id: \.offset) { _, part in
                            HStack(spacing: 2) {
                                if selection.showWindowTags {
                                    Text(verbatim: part.window.tag).font(Font(size.font))
                                }
                                Text(verbatim: part.value.menuBarFigure)
                                    .font(Font(size.font))
                                    .foregroundStyle(segment.stale ? Color.secondary : Color(nsColor: part.tone.menuColor))
                            }
                        }
                    }
                    .fixedSize()
                    .padding(.leading, 2)
                }
            }
        }
    }

}

// MARK: - Launch at login

/// The login item switch, drawn from `SMAppService.mainApp.status` and re-read whenever the app
/// comes forward, since System Settings can revoke it without telling us. Only the user's press
/// registers anything; the uninvited first-launch default stays behind its own gate
/// (`BrimFeatures.launchAtLoginDefault`). A build-tree copy reads but never writes, because
/// `SMAppService.mainApp` registers the RUNNING bundle and would aim the login item at a build tree.
struct BrimLaunchAtLoginRow: View {
    @State private var state: LaunchAtLoginState = .notRegistered
    @State private var failure: LaunchAtLoginFailure?
    @Environment(\.colorScheme) private var scheme

    private var manageable: Bool { BuildVariant.ownsSharedChoices }

    var body: some View {
        let lines = manageable
            ? [state.noticeKey.map { L($0) }, failure?.message].compactMap { $0 }
            : [L("This build does not save these settings; the installed app does.")]
        VStack(alignment: .leading, spacing: 0) {
            BrimSettingsRow(title: L("Launch at login"),
                            subtitle: lines.isEmpty ? nil : lines.joined(separator: " ")) {
                HStack(spacing: 10) {
                    if manageable, LaunchAtLoginState.offersSystemSettings(for: state, failure: failure) {
                        Button(L("Open Login Items")) { LaunchAtLoginService.openLoginItems() }
                            .buttonStyle(BrimSettingsButtonStyle())
                    }
                    BrimSwitch(L("Launch at login"), isOn: Binding(get: { state.isRegistered }, set: { setRegistered($0) }))
                        .disabled(!manageable)
                }
            }
        }
        .onAppear { refresh() }
        .onReceive(NotificationCenter.default.publisher(
            for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
    }

    private func refresh() {
        state = LaunchAtLoginService.current
        failure = LaunchAtLoginState.surviving(failure, beside: state)
    }

    private func setRegistered(_ registered: Bool) {
        var thrown: Error?
        do { try LaunchAtLoginService.setRegistered(registered) } catch { thrown = error }
        failure = thrown.map { LaunchAtLoginFailure(wanted: registered, message: $0.localizedDescription) }
        refresh()
    }
}

extension BrimMenuSelection.Window {
    /// The small dimmed name before a figure in the menu bar: 5H / W / F (Turkish 5S / H / F).
    var tag: String {
        switch self {
        case .fiveHour: L("5H")
        case .weekly: L("W")
        case .fable: L("F")
        }
    }
}

extension BrimMenuSelection.Part.Tone? {
    /// Green, orange, red: the system tones, which macOS already tunes for light and dark bars.
    var menuColor: NSColor {
        switch self {
        case .fine: .systemGreen
        case .watch: .systemOrange
        case .low: .systemRed
        case nil: .labelColor
        }
    }
}

extension String {
    /// A figure as the menu bar shows it: the window tag already says it is a share, so the
    /// percent sign is dropped ("%84" / "84%" -> "84").
    var menuBarFigure: String { replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces) }
}

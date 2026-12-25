import SwiftUI

/// The settings window's building blocks (design: .brimbar-work/design/Settings-*.png): a titled
/// group card with hairline-separated rows, the toolbar tabs, the live-mode note and the status
/// dot. The window is the panel's glass, so the colours are `BrimTheme.glass`.

enum BrimSettingsTab: String, CaseIterable, Identifiable {
    case general, accounts, notifications, advanced
    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: L("General")
        case .accounts: L("Accounts")
        case .notifications: L("Notifications")
        case .advanced: L("Advanced")
        }
    }

    var symbol: String {
        switch self {
        case .general: "slider.horizontal.3"
        case .accounts: "person"
        case .notifications: "bell"
        case .advanced: "gearshape.2"
        }
    }

    /// The icon's width in whole points. The toolbar measures the tabs once, before the window is on
    /// a screen, where a symbol rounds to another width than on a Retina one. Half a point more was
    /// enough for the tabs with icons to count as too wide, in Chinese in every window.
    var symbolWidth: CGFloat {
        switch self {
        case .general: 15
        case .accounts, .notifications: 14
        case .advanced: 19
        }
    }

    /// Whether the page reads well in two columns.
    var splits: Bool { self == .general || self == .accounts }
}

/// The tab in front. Outside the views, because the tabs live in the window's title row (a toolbar
/// item with a view tree of its own) and the page they choose in the window.
@MainActor
@Observable
final class BrimSettingsNavigation {
    static let shared = BrimSettingsNavigation()
    var tab: BrimSettingsTab = SettingsCaptureLaunch.openingTab ?? .general
}

enum BrimSettingsMetrics {
    static let openingSize = CGSize(width: 680, height: 600)
    static let minimumSize = CGSize(width: 560, height: 400)
}

/// The tabs in the window's title row, in one capsule of Liquid Glass. A narrow window gets them
/// without icons, and this view is what chooses: its smallest width is then the words', so the
/// toolbar narrows it. Told from outside, a window that shrank in one step had already dropped the
/// wider tabs from its toolbar, and they did not come back.
struct BrimSettingsTabBar: View {
    let navigation: BrimSettingsNavigation
    let settings: SettingsStore
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ViewThatFits(in: .horizontal) {
            bar(icons: true)
            bar(icons: false)
        }
        // A language switch renames the tabs (BrimSettingsView does the same for its page).
        .id(settings.languageOverride ?? "system")
    }

    private func bar(icons: Bool) -> some View {
        let theme = BrimTheme.glass(scheme)
        return HStack(spacing: 2) {
            ForEach(BrimSettingsTab.allCases) { tab in
                let selected = tab == navigation.tab
                Button { navigation.tab = tab } label: {
                    HStack(spacing: 6) {
                        if icons {
                            Image(systemName: tab.symbol).font(.system(size: 12))
                                .frame(width: tab.symbolWidth)
                                .foregroundStyle(selected ? theme.accent : theme.text2)
                        }
                        Text(tab.title)
                            // One weight for all, so the bar keeps its width from tab to tab.
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(selected ? theme.text : theme.text2)
                            .fixedSize()
                    }
                    .padding(.horizontal, 12).frame(height: 28)
                    .background(selected ? theme.text.opacity(0.13) : .clear, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(3)
        .brimGlassBar(theme)
    }
}

/// A titled group: the title above, the rows in one card.
struct BrimSettingsGroup<Content: View, Accessory: View>: View {
    let title: String
    @ViewBuilder var accessory: Accessory
    @ViewBuilder var content: Content
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = BrimTheme.glass(scheme)
        VStack(alignment: .leading, spacing: 8) {
            if !title.isEmpty || !(accessory is EmptyView) {
                HStack {
                    Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(theme.text)
                    Spacer(minLength: 8)
                    accessory
                }
                .padding(.horizontal, 4)
            }
            BrimSettingsCard { content }
        }
    }
}

extension BrimSettingsGroup where Accessory == EmptyView {
    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.init(title: title, accessory: { EmptyView() }, content: content)
    }
}

struct BrimSettingsCard<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = BrimTheme.glass(scheme)
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .brimCard(theme)
    }
}

struct BrimSettingsDivider: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View { BrimTheme.glass(scheme).hairline.frame(height: 1) }
}

/// Title (and an optional second line) on the left, the control on the right.
struct BrimSettingsRow<Control: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var control: Control
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let theme = BrimTheme.glass(scheme)
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13)).foregroundStyle(enabled ? theme.text : theme.text2)
                    .fixedSize(horizontal: false, vertical: true)
                if let subtitle {
                    Text(subtitle).font(.system(size: 11)).foregroundStyle(theme.text2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            control
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(minHeight: 44)
    }
}

/// The one line that says why the controls under it are off.
struct BrimLiveModeNote: View {
    let text: String
    var boxed = true
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = BrimTheme.glass(scheme)
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "lock").font(.system(size: 11)).foregroundStyle(theme.text2)
            Text(text).font(.system(size: 12)).foregroundStyle(theme.text2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, boxed ? 12 : 4)
        .padding(.vertical, boxed ? 9 : 0)
        .background {
            if boxed {
                RoundedRectangle(cornerRadius: 8).strokeBorder(theme.hairline, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
        }
    }
}

/// A coloured dot and its word; colour never carries the meaning alone.
struct BrimStatusLabel: View {
    enum Tone { case good, warn, critical, neutral, outline }
    let text: String
    let tone: Tone
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = BrimTheme.glass(scheme)
        HStack(spacing: 6) {
            Group {
                if tone == .outline {
                    Circle().stroke(theme.text3, lineWidth: 1)
                } else {
                    Circle().fill(dot(theme))
                }
            }
            .frame(width: 7, height: 7)
            Text(text).font(.system(size: 12)).foregroundStyle(ink(theme)).lineLimit(1).fixedSize()
        }
    }

    private func dot(_ theme: BrimTheme) -> Color {
        switch tone {
        case .good: theme.accentFill
        case .warn: theme.warnFill
        case .critical: theme.criticalFill
        case .neutral, .outline: theme.text3
        }
    }

    private func ink(_ theme: BrimTheme) -> Color {
        switch tone {
        case .warn: theme.warn
        case .critical: theme.critical
        case .good: theme.text
        case .neutral, .outline: theme.text2
        }
    }
}

/// Small capsule button in the settings' quiet style.
struct BrimSettingsButtonStyle: ButtonStyle {
    var prominent = false
    /// The word's own colour, for a button that asks for attention.
    var ink: Color?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let theme = BrimTheme.glass(scheme)
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(prominent && enabled ? theme.surface : enabled ? ink ?? theme.text : theme.text3)
            .padding(.horizontal, 12).frame(height: 24)
            .background(prominent && enabled ? theme.accent : theme.text.opacity(enabled ? 0.08 : 0.04), in: Capsule())
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

extension EnvironmentValues {
    /// The columns the window has room for (`BrimSettingsLayout`).
    @Entry var brimSettingsColumns = 1
}

/// A switch in the usagebar teal; segmented pickers keep the system's own selected look.
/// `label` is what VoiceOver says; on screen the row's title is beside it.
struct BrimSwitch: View {
    let label: String
    let isOn: Binding<Bool>
    @Environment(\.colorScheme) private var scheme

    init(_ label: String, isOn: Binding<Bool>) {
        self.label = label
        self.isOn = isOn
    }

    var body: some View {
        Toggle(label, isOn: isOn).toggleStyle(.switch).labelsHidden()
            .tint(BrimTheme.glass(scheme).accent)
    }
}

import SwiftUI

/// What the panel's Customize button changes, as bindings and closures: the view knows nothing
/// about the app's stores.
struct BrimPanelCustomize {
    var accent: Binding<BrimAccent>
    var gauge: Binding<BrimGaugeStyle>
    var menuBar: Binding<BrimMenuBarText>
    /// Accounts hidden from the panel, by name. Hidden is only that: they are still read, still
    /// notify, and stay in Settings.
    var hidden: [(id: String, name: String)] = []
    /// False when one card is left.
    var canHide = true
    /// Keep the cards where the user put them: account ids, column by column. Empty: the panel
    /// arranges them itself again.
    var arrange: ([[String]]) -> Void = { _ in }
    var hide: (String) -> Void = { _ in }
    var show: (String) -> Void = { _ in }
}

/// The choices under the header while Customize is open, on one line where the panel is wide
/// enough: colour, how limits are drawn, what the menu bar shows, the card columns, and the hidden
/// accounts.
struct BrimCustomizeBar: View {
    let customize: BrimPanelCustomize
    let theme: BrimTheme
    /// 0: as the panel arranges them.
    let columns: Binding<Int>
    let mostColumns: Int
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        BrimFlow(spacing: 14, lineSpacing: 7) {
            HStack(spacing: 6) {
                ForEach(BrimAccent.allCases) { swatch($0) }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(L("Color"))
            choice(L("Gauge"), customize.gauge,
                   [(.notch, L("Notch")), (.segments, L("Segments")), (.numbers, L("Numbers"))])
            choice(L("Menu bar"), customize.menuBar,
                   [(.glyph, L("Icon")), (.percent, L("Icon + %")), (.selected, L("Accounts"))])
            if mostColumns > 1 {
                choice(L("Columns"), columns, [(0, L("Auto"))] + (1...mostColumns).map { ($0, "\($0)") })
            }
            ForEach(customize.hidden, id: \.id) { account in
                Button { customize.show(account.id) } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus").font(.system(size: 9, weight: .semibold))
                        Text(verbatim: account.name).lineLimit(1)
                    }
                    .padding(.horizontal, 8).frame(height: 20)
                    .background(theme.text.opacity(0.09), in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(L("Show in the panel"))
                .accessibilityLabel(account.name + ", " + L("Show in the panel"))
            }
        }
        .font(.system(size: 11)).foregroundStyle(theme.text2)
    }

    private func swatch(_ accent: BrimAccent) -> some View {
        let selected = customize.accent.wrappedValue == accent
        return Button { customize.accent.wrappedValue = accent } label: {
            Circle().fill(Color(hex: scheme == .dark ? accent.dark : accent.light))
                .overlay(Circle().strokeBorder(theme.text.opacity(0.25), lineWidth: 0.5))
                .frame(width: 13, height: 13)
                .overlay(Circle().stroke(selected ? theme.text : .clear, lineWidth: 1.5).padding(-3))
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(name(accent))
        .accessibilityLabel(name(accent))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func name(_ accent: BrimAccent) -> String {
        switch accent {
        case .blue: L("Blue")
        case .green: L("Green")
        case .pink: L("Pink")
        case .yellow: L("Yellow")
        case .ink: L("Ink")
        }
    }

    private func choice<Value: Hashable>(_ title: String, _ selection: Binding<Value>,
                                         _ options: [(Value, String)]) -> some View {
        HStack(spacing: 6) {
            Text(title).fixedSize()
            HStack(spacing: 0) {
                ForEach(options, id: \.0) { value, name in
                    let selected = selection.wrappedValue == value
                    Button { selection.wrappedValue = value } label: {
                        Text(name).fontWeight(selected ? .medium : .regular)
                            .foregroundStyle(selected ? theme.text : theme.text2)
                            .fixedSize()
                            .padding(.horizontal, 7).frame(height: 18)
                            .background(selected ? theme.text.opacity(0.13) : .clear, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(1)
            .background(theme.text.opacity(0.06), in: Capsule())
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

import SwiftUI

/// The confirm card in place of an account's reset line:
/// which account, which reset, each window it gives back from now to 100%, that it cannot be
/// undone. Cancel is the default and has the focus; "Use reset" is the secondary button.
struct BrimResetConfirmView: View {
    let row: BrimPanelModel.Row
    let kind: BrimPanelModel.ResetKind
    let theme: BrimTheme
    /// Every kind this account can spend now; more than one offers the choice.
    var kinds: [BrimPanelModel.ResetKind] = []
    var onChoose: (BrimPanelModel.ResetKind) -> Void = { _ in }
    var onCancel: () -> Void
    /// nil = nothing can spend the reset; the button shows disabled.
    var onUse: (() -> Void)?
    /// The percentage spelling of the panel ("%100" in Turkish).
    var format = BrimPanelModel.Format(locale: Locale(identifier: AppLocale.identifier))
    var used = false

    @FocusState private var cancelFocused: Bool
    private var words: BrimPanelText { BrimPanelText(localize: L) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(String(format: L("Use a reset on %@?"), row.name))
                .font(.system(size: 13, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
            if kinds.count > 1 {
                BrimSegmented(options: kinds.map { ($0, words.kindName($0)) },
                              selection: Binding(get: { kind }, set: { onChoose($0) }))
                    .padding(.top, 8)
            } else {
                Text(words.kindName(kind)).font(.system(size: 12)).foregroundStyle(theme.text2)
                    .padding(.top, 2)
            }
            VStack(alignment: .leading, spacing: 3) {
                ForEach(Array(BrimPanelModel.resetEffects(row, kind: kind).enumerated()), id: \.offset) { _, effect in
                    change(words.window(effect.window), effect.before)
                }
            }
            .font(.system(size: 12))
            .padding(.top, 8)
            Text(L("Can't be undone."))
                .font(.system(size: 12)).foregroundStyle(theme.text2)
                .padding(.top, 6)
            HStack(spacing: 6) {
                Spacer()
                Button(L("Reset now")) { onUse?() }
                    .buttonStyle(BrimSoftButtonStyle(theme: theme, ink: theme.critical))
                    .disabled(onUse == nil)
                Button(L("Cancel"), action: onCancel)
                    .buttonStyle(BrimFilledButtonStyle(theme: theme))
                    .keyboardShortcut(.defaultAction)
                    .focused($cancelFocused)
            }
            .padding(.top, 10)
        }
        .padding(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
        // A second layer of the card's own tint, so the question stands out and the glass stays.
        .background(theme.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(theme.hairline))
        .onAppear { cancelFocused = true }
    }

    /// "5 hours %12 → %100".
    private func change(_ label: String, _ cell: BrimPanelModel.Cell) -> some View {
        (Text(label).foregroundColor(theme.text2) + Text(verbatim: " ")
            + Text(cell.displayed(used: used, format: format).percentText).foregroundColor(theme.ink(cell.level))
            + Text(verbatim: " → ") + Text(verbatim: format.percent(used ? 0 : 100)).foregroundColor(theme.accent).fontWeight(.semibold))
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct BrimLinkButtonStyle: ButtonStyle {
    let color: Color
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13))
            .foregroundStyle(color)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(Rectangle())
    }
}

struct BrimSoftButtonStyle: ButtonStyle {
    let theme: BrimTheme
    let ink: Color
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(enabled ? ink : theme.text3)
            .padding(.horizontal, 11).padding(.vertical, 3)
            .background(theme.text.opacity(enabled ? 0.10 : 0.05), in: Capsule())
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

struct BrimFilledButtonStyle: ButtonStyle {
    let theme: BrimTheme
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(theme.surface)
            .padding(.horizontal, 11).padding(.vertical, 3)
            .background(theme.accent, in: Capsule())
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// The design's segmented control: a muted track, the chosen segment on a raised surface. Drawn
/// here so the system accent colour never paints it.
struct BrimSegmented<Value: Hashable>: View {
    let options: [(Value, String)]
    @Binding var selection: Value
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let theme = BrimTheme.glass(scheme)
        HStack(spacing: 2) {
            ForEach(options.indices, id: \.self) { index in
                let (value, title) = options[index]
                let selected = value == selection
                Button { selection = value } label: {
                    Text(title)
                        .font(.system(size: 12, weight: selected ? .medium : .regular))
                        .foregroundStyle(!enabled ? theme.text3 : selected ? theme.text : theme.text2)
                        .lineLimit(1).fixedSize()
                        .padding(.horizontal, 10).frame(height: 22)
                        .background {
                            if selected {
                                Capsule().fill(scheme == .dark ? theme.mutedFill : theme.surface)
                                    .shadow(color: .black.opacity(scheme == .dark ? 0 : 0.12), radius: 0.5, y: 0.5)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(theme.text.opacity(0.07), in: Capsule())
    }
}

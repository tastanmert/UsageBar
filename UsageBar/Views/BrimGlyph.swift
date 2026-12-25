import AppKit
import SwiftUI

/// The mark as the menu bar draws it (BrimMark has the geometry). The existing internal names are
/// retained for callers.
enum BrimCup {
    /// One mark, or one per account side by side. A tick that is spent stays, at a third of the
    /// ink; stale readings keep their ticks at half.
    static func templateImage(_ glyphs: [BrimPanelModel.Glyph], height: CGFloat = 18) -> NSImage {
        let scale = height / BrimMark.size.height
        let advance = BrimMark.size.width + 7
        let width = CGFloat(max(glyphs.count, 1)) * advance - 7
        // Flipped, as SwiftUI's canvas is: the five hours stand over the seven days.
        let image = NSImage(size: NSSize(width: width * scale, height: height), flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.scaleBy(x: scale, y: scale)
            for glyph in glyphs {
                for tick in BrimMark.ticks(fiveHour: glyph.fiveHourFill, weekly: glyph.weeklyFill) {
                    context.addPath(path(tick))
                    context.setFillColor(gray: 0, alpha: opacity(tick, dimmed: glyph.dashed))
                    context.fillPath()
                }
                context.translateBy(x: advance, y: 0)
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "UsageBar"
        return image
    }

    static func templateImage(_ glyph: BrimPanelModel.Glyph, height: CGFloat = 18) -> NSImage {
        templateImage([glyph], height: height)
    }

    static func path(_ tick: BrimMark.Tick) -> CGPath {
        CGPath(roundedRect: tick.rect, cornerWidth: BrimMark.tick / 2, cornerHeight: BrimMark.tick / 2, transform: nil)
    }

    static func opacity(_ tick: BrimMark.Tick, dimmed: Bool) -> CGFloat {
        tick.on ? (dimmed ? 0.5 : 1) : (dimmed ? 0.18 : 0.32)
    }
}

/// The same mark in the panel's header.
struct BrimCupMark: View {
    var fill: Double?
    var weeklyFill: Double?
    var ink: Color
    var dimmed = false

    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / BrimMark.size.width, y: size.height / BrimMark.size.height)
            for tick in BrimMark.ticks(fiveHour: fill, weekly: weeklyFill) {
                context.fill(Path(BrimCup.path(tick)), with: .color(ink.opacity(BrimCup.opacity(tick, dimmed: dimmed))))
            }
        }
        .frame(width: BrimMark.size.width, height: BrimMark.size.height)
        .accessibilityHidden(true)
    }
}

/// What the user picked for the look: the accent colour and how limits are drawn. Every view reads
/// it through `BrimTheme.of`, so a change repaints all of them.
@MainActor
@Observable
final class BrimLook {
    static let shared = BrimLook()

    var accent: BrimAccent {
        didSet { UserDefaults.standard.set(accent.rawValue, forKey: BrimAccent.defaultsKey) }
    }
    var gauge: BrimGaugeStyle {
        didSet { UserDefaults.standard.set(gauge.rawValue, forKey: BrimGaugeStyle.defaultsKey) }
    }

    private init() {
        let defaults = UserDefaults.standard
        accent = BrimAccent(rawValue: defaults.string(forKey: BrimAccent.defaultsKey) ?? "") ?? .blue
        gauge = BrimGaugeStyle(rawValue: defaults.string(forKey: BrimGaugeStyle.defaultsKey) ?? "") ?? .notch
    }
}

/// The app's palette, light and dark: cool greys, one accent of the user's choice, orange and red
/// for a limit running low. Picked by the view's colour scheme so the panel follows the system
/// appearance (and so an offscreen render can pin either).
struct BrimTheme {
    let ground, surface, surface2, text: Color
    var text2, text3, hairline: Color
    /// A card on the panel, and the line around it.
    var card, edge: Color
    /// Laid over the system's glass so words stay readable on any desktop. Clear off the glass.
    var veil = Color.clear
    var accent, accentFill: Color
    var warn, critical: Color
    let warnFill, criticalFill: Color
    /// What is left of a limit with plenty in it, and the line under it.
    let fill: Color
    var mutedFill: Color

    @MainActor static func of(_ scheme: ColorScheme) -> BrimTheme { of(scheme, accent: BrimLook.shared.accent) }

    static func of(_ scheme: ColorScheme, accent: BrimAccent) -> BrimTheme {
        var theme = scheme == .dark ? dark : light
        theme.accent = Color(hex: scheme == .dark ? accent.dark : accent.light)
        theme.accentFill = theme.accent
        return theme
    }

    /// The colours over Liquid Glass, where what is behind the panel shows through: greys that
    /// follow the glass instead of fixed ones, stronger warnings, and cards that settle the glass
    /// under the numbers. The glass itself is the popover's own, so it follows the system's
    /// Liquid Glass setting and Reduce Transparency.
    @MainActor static func glass(_ scheme: ColorScheme) -> BrimTheme {
        var theme = of(scheme)
        if scheme == .dark {
            (theme.text2, theme.text3) = (.white.opacity(0.80), .white.opacity(0.70))
            (theme.veil, theme.card) = (.black.opacity(0.20), .black.opacity(0.28))
            (theme.edge, theme.hairline) = (.white.opacity(0.12), .white.opacity(0.16))
            (theme.warn, theme.critical) = (Color(hex: 0xFFC581), Color(hex: 0xFFAE98))
            theme.mutedFill = .white.opacity(0.24)
        } else {
            (theme.text2, theme.text3) = (theme.text.opacity(0.80), theme.text.opacity(0.72))
            (theme.veil, theme.card) = (.white.opacity(0.24), .white.opacity(0.48))
            (theme.edge, theme.hairline) = (.white.opacity(0.55), theme.text.opacity(0.14))
            (theme.warn, theme.critical) = (Color(hex: 0x7C3D00), Color(hex: 0x98260A))
        }
        return theme
    }

    private static let light = BrimTheme(
        ground: Color(hex: 0xF1F3F6), surface: Color(hex: 0xF7F9FB), surface2: Color(hex: 0xFFFFFF),
        text: Color(hex: 0x1B1E24), text2: Color(hex: 0x596070), text3: Color(hex: 0x6C7382),
        hairline: Color(hex: 0xDFE3E9),
        card: .white.opacity(0.74), edge: Color(hex: 0x141E32).opacity(0.09),
        accent: .clear, accentFill: .clear,
        warn: Color(hex: 0x9A4C00), critical: Color(hex: 0xB5320F),
        warnFill: Color(hex: 0xE8982F), criticalFill: Color(hex: 0xE0633C),
        fill: Color(hex: 0x4C5360), mutedFill: Color(hex: 0x141E32).opacity(0.16))

    private static let dark = BrimTheme(
        ground: Color(hex: 0x15181D), surface: Color(hex: 0x1B1F26), surface2: Color(hex: 0x252A32),
        text: Color(hex: 0xF2F3F5), text2: Color(hex: 0xA9AEB8), text3: Color(hex: 0x8F95A1),
        hairline: Color(hex: 0x323842),
        card: .white.opacity(0.06), edge: .white.opacity(0.09),
        accent: .clear, accentFill: .clear,
        warn: Color(hex: 0xFFB65E), critical: Color(hex: 0xFF8B6B),
        warnFill: Color(hex: 0xFFB65E), criticalFill: Color(hex: 0xFF8B6B),
        fill: Color(hex: 0xD5D9E0), mutedFill: .white.opacity(0.20))

    /// Number colour for a window: plain text while there is plenty, the level's colour below.
    func ink(_ level: BrimPanelModel.Level?) -> Color {
        switch level {
        case .low: warn
        case .critical, .limit: critical
        default: text
        }
    }

    func barFill(_ level: BrimPanelModel.Level?) -> Color {
        switch level {
        case .low: warnFill
        case .critical, .limit: criticalFill
        default: fill
        }
    }
}

extension View {
    /// A group of controls in a capsule of Liquid Glass; a soft fill before macOS 26.
    @ViewBuilder func brimGlassBar(_ theme: BrimTheme) -> some View {
        if #available(macOS 26.0, *) {
            glassEffect(.regular.interactive(), in: Capsule())
        } else {
            background(theme.text.opacity(0.07), in: Capsule())
        }
    }

    /// A card on the panel.
    func brimCard(_ theme: BrimTheme) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return background(theme.card, in: shape).overlay(shape.strokeBorder(theme.edge, lineWidth: 0.5))
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: 1)
    }
}


struct BrimProviderMark: View {
    let provider: String
    var monochrome = false
    var size: CGFloat = 14
    /// For a mark without a colour of its own. `.primary` fades on a window of glass.
    var ink: Color = .primary
    var body: some View {
        if let path = ProviderMarks.path(for: provider) {
            ProviderIconShape(pathData: path)
                .fill(monochrome ? ink : ProviderBrand.markHex(for: provider).map { Color(hex: $0) } ?? ink)
                .frame(width: size, height: size)
                .accessibilityLabel(provider == "claude" ? "Claude" : provider == "gemini" ? "Gemini" : "OpenAI")
        }
    }

    @MainActor static func image(_ provider: String, size: CGFloat = 14) -> NSImage? {
        let renderer = ImageRenderer(content: BrimProviderMark(provider: provider, monochrome: true, size: size))
        renderer.scale = 2
        let image = renderer.nsImage
        image?.isTemplate = true
        return image
    }
}

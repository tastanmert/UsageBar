import AppKit

/// The "Selected accounts" menu bar strip drawn as one image: each account's mark, then its
/// figures, on one compact line.
///
/// Colour carries the state (green / orange / red, BrimMenuSelection.Part.Tone). It drops to the
/// menu bar's own text colour where colour stops helping: an old reading kept after a failed
/// refresh is drawn dimmed and uncoloured, and with Increase Contrast on the whole strip becomes a
/// template image so macOS draws it like any other menu bar item.
@MainActor
enum BrimMenuStrip {
    struct Style: Equatable {
        var showWindowTags: Bool
        var monochrome: Bool
    }

    static var currentMonochrome: Bool { NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast }

    /// The sizes the strip is drawn at. The window tags are set in the figures' own type, so the two
    /// read as one word, in bold: coloured figures read thinner than the clock's black ones. The first
    /// size makes the marks as tall as the menu bar's other icons and still fits a MacBook's menu bar
    /// with three accounts, three of their figures at 100. The rest are for a menu bar without the
    /// room (`MenuStripFit`): a little smaller, then each account's lowest limit alone at the full
    /// size, which reads better than all of them in small print.
    struct Size {
        var text: CGFloat
        /// The marks leave a tenth of their box empty on each side; the gaps around them count that.
        var mark: CGFloat
        var tightestOnly = false

        var font: NSFont { .monospacedDigitSystemFont(ofSize: text, weight: .bold) }

        static let all = [Size(text: 13.5, mark: 19), Size(text: 12.5, mark: 17),
                          Size(text: 13.5, mark: 19, tightestOnly: true), Size(text: 12.5, mark: 17, tightestOnly: true)]

        func shown(_ segments: [BrimMenuSelection.Segment]) -> [BrimMenuSelection.Segment] {
            tightestOnly ? segments.map(\.tightestOnly) : segments
        }
    }

    private static let markGap: CGFloat = 1
    private static let segmentGap: CGFloat = 5
    private static let partGap: CGFloat = 5
    /// Wider where the figure has no colour of its own to tell it from its tag.
    private static func tagGap(coloured: Bool) -> CGFloat { coloured ? 2 : 3.5 }

    /// The strip's width at each of `Size.all`.
    static func widths(_ segments: [BrimMenuSelection.Segment], style: Style) -> [Double] {
        Size.all.map { size in width(size.shown(segments).map { layout($0, style: style, size: size) }, size: size) }
    }

    private static func width(_ laidOut: [Lines], size: Size) -> CGFloat {
        ceil(max(1, laidOut.reduce(CGFloat(0)) { $0 + size.mark + markGap + $1.width }
            + segmentGap * CGFloat(max(0, laidOut.count - 1))))
    }

    static func image(_ segments: [BrimMenuSelection.Segment], style: Style, size: Size) -> NSImage {
        observeContrastOnce()
        let segments = size.shown(segments)
        let height = max(NSStatusBar.system.thickness, 22)
        let laidOut = segments.map { layout($0, style: style, size: size) }
        let markSize = size.mark
        // Rendered once here, not on every draw of the image.
        let marks = segments.map { BrimProviderMark.image($0.provider, size: markSize) }
        let image = NSImage(size: NSSize(width: width(laidOut, size: size), height: height), flipped: false) { _ in
            var x: CGFloat = 0
            for ((segment, lines), mark) in zip(zip(segments, laidOut), marks) {
                if let mark {
                    let rect = NSRect(x: x, y: (height - markSize) / 2, width: markSize, height: markSize)
                    tinted(mark, color(.mark, style: style, stale: segment.stale)).draw(in: rect)
                }
                x += markSize + markGap
                let strings = lines.strings
                let lineHeights = strings.map { $0.size().height }
                let total = lineHeights.reduce(0, +) - (strings.count > 1 ? 1 : 0)
                var y = (height + total) / 2
                for (string, lineHeight) in zip(strings, lineHeights) {
                    y -= lineHeight
                    string.draw(at: NSPoint(x: x, y: y))
                    y += strings.count > 1 ? 1 : 0
                }
                x += lines.width + segmentGap
            }
            return true
        }
        image.isTemplate = style.monochrome
        return image
    }

    /// Increase Contrast flips the strip to monochrome without waiting for the next refresh.
    private static var observing = false
    private static func observeContrastOnce() {
        guard !observing else { return }
        observing = true
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { UsageStore.shared.onChange?() }
        }
    }

    // MARK: Layout

    private struct Lines {
        var strings: [NSAttributedString]
        var width: CGFloat
    }

    private static func layout(_ segment: BrimMenuSelection.Segment, style: Style, size: Size) -> Lines {
        var strings = [line(segment, parts: segment.parts, style: style, size: size)]
        if let label = segment.label {
            let labelString = NSAttributedString(string: label + " ", attributes: [
                .font: size.font, .foregroundColor: color(.tag, style: style, stale: segment.stale),
            ])
            strings[0] = { let m = NSMutableAttributedString(attributedString: labelString); m.append(strings[0]); return m }()
        }
        return Lines(strings: strings, width: ceil(strings.map { $0.size().width }.max() ?? 0))
    }

    private static func line(_ segment: BrimMenuSelection.Segment, parts: [BrimMenuSelection.Part], style: Style,
                             size: Size) -> NSAttributedString {
        let result = NSMutableAttributedString()
        /// `gap` is the room after the text, as kerning on its last character.
        func append(_ text: String, _ ink: Ink, gap: CGFloat) {
            let piece = NSMutableAttributedString(string: text, attributes: [
                .font: size.font, .foregroundColor: color(ink, style: style, stale: segment.stale),
            ])
            if gap > 0, let last = text.indices.last {
                piece.addAttribute(.kern, value: gap, range: NSRange(last..., in: text))
            }
            result.append(piece)
        }
        let tagGap = tagGap(coloured: !style.monochrome && !segment.stale)
        for (index, part) in parts.enumerated() {
            if style.showWindowTags { append(part.window.tag, .tag, gap: tagGap) }
            append(part.value.menuBarFigure, .figure(part.tone), gap: index < parts.count - 1 ? partGap : 0)
        }
        return result
    }

    private enum Ink { case mark, tag, figure(BrimMenuSelection.Part.Tone?) }

    private static func color(_ ink: Ink, style: Style, stale: Bool) -> NSColor {
        // A template image keeps only alpha: black, dimmed where the reading is old.
        if style.monochrome { return NSColor.black.withAlphaComponent(stale ? 0.5 : 1) }
        let text = stale ? NSColor.secondaryLabelColor : NSColor.labelColor
        switch ink {
        case .mark, .tag: return text
        case .figure(let tone): return stale ? text : tone.menuColor
        }
    }

    private static func tinted(_ image: NSImage, _ color: NSColor) -> NSImage {
        NSImage(size: image.size, flipped: false) { rect in
            image.draw(in: rect)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
    }
}

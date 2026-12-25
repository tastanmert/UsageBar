import CoreGraphics
import Foundation

/// How a limit is drawn in the panel (Customize > Gauge).
enum BrimGaugeStyle: String, CaseIterable, Identifiable {
    /// A thin line with one notch where the time left until the reset stands.
    case notch
    /// The line cut into the window's own hours or days.
    case segments
    /// The figures alone.
    case numbers
    var id: String { rawValue }
    static let defaultsKey = "brimGauge"
}

/// The app's one accent colour (Customize): the notch of a limit spent too fast, buttons, the
/// usage chart. States keep their own orange and red whatever is chosen here.
enum BrimAccent: String, CaseIterable, Identifiable {
    case blue, green, pink, yellow, ink
    var id: String { rawValue }
    static let defaultsKey = "brimAccent"

    var dark: UInt32 {
        switch self {
        case .blue: 0x5AA9FF
        case .green: 0x4FD1A5
        case .pink: 0xFF7E9D
        case .yellow: 0xFFD24A
        case .ink: 0xF2F3F5
        }
    }

    /// Dark enough for small text on a white card.
    var light: UInt32 {
        switch self {
        case .blue: 0x0A66D8
        case .green: 0x0A7A54
        case .pink: 0xC92A55
        case .yellow: 0x8A6100
        case .ink: 0x1B1E24
        }
    }
}

/// One limit's line: how much of it is filled, and where its notch stands. Pure, so the panel, the
/// widget and tests/brimpanel share one calculation.
///
/// The notch is the time left until the reset as a share of the window. A limit spent evenly has
/// its fill end on the notch; `behind` says the fill ends clearly short of it, so the limit is
/// going faster than the time is.
struct BrimGauge: Equatable {
    static let fiveHours: TimeInterval = 5 * 3600
    static let week: TimeInterval = 7 * 24 * 3600
    /// Percent points short of even spending before the notch is coloured: closer than this is
    /// noise, most of all in a window that has just opened.
    static let tolerance = 5.0

    /// 0...1 of the line, as shown (what is left, or what is used).
    var fill: Double
    /// 0...1 of the line; nil with no reset time, or one that does not belong to this window.
    var notch: Double?
    var behind = false

    init(remaining: Double?, timeLeft: TimeInterval?, length: TimeInterval, used: Bool = false) {
        let left = remaining.map { min(max($0, 0), 100) }
        fill = left.map { (used ? 100 - $0 : $0) / 100 } ?? 0
        guard let timeLeft, timeLeft > 0, length > 0, timeLeft <= length * 1.02 else { return }
        let share = min(timeLeft / length, 1)
        notch = used ? 1 - share : share
        if let left, left > 0 { behind = share * 100 - left > Self.tolerance }
    }

    // MARK: Drawing

    struct Line: Equatable {
        /// Where the fill ends; 0 draws none.
        var fillEnd: CGFloat
        /// The notch's centre, nil with none.
        var notchX: CGFloat?
        /// The gap the notch stands in: neither the line nor its fill is drawn there.
        var cut: ClosedRange<CGFloat>?
    }

    static let cutWidth: CGFloat = 4.5
    /// Closer to an end than this, the notch would leave a crumb of line beside it.
    static let inset: CGFloat = 6
    /// A shorter piece of fill than this past the gap reads as dirt, not as fill.
    static let crumb: CGFloat = 2.5

    /// The line at this width. `thickness` is the shortest fill that still shows, a round dot.
    func line(width: CGFloat, thickness: CGFloat = 3) -> Line {
        var end = fill > 0 ? min(width, max(thickness, width * fill)) : 0
        guard let notch, width > 2 * Self.inset else { return Line(fillEnd: end, notchX: nil, cut: nil) }
        // On half points, so its edges are sharp on a Retina display.
        let x = (min(max(width * notch, Self.inset), width - Self.inset) * 2).rounded() / 2
        let cut = (x - Self.cutWidth / 2)...(x + Self.cutWidth / 2)
        if end > cut.lowerBound, end < cut.upperBound + Self.crumb { end = cut.lowerBound }
        return Line(fillEnd: end, notchX: x, cut: cut)
    }

    /// The line in `count` pieces: each piece's range, and how much of it is filled (0...1).
    func pieces(_ count: Int, width: CGFloat, gap: CGFloat = 2.5) -> [(range: ClosedRange<CGFloat>, fill: Double)] {
        guard count > 0, width > gap * CGFloat(count - 1) else { return [] }
        let piece = (width - gap * CGFloat(count - 1)) / CGFloat(count)
        return (0..<count).map { index in
            let start = CGFloat(index) * (piece + gap)
            return (start...(start + piece), min(max(fill * Double(count) - Double(index), 0), 1))
        }
    }
}

/// The app's mark: five ticks for the 5-hour window over seven for the week, the filled ones being
/// what is left. 20 × 18 points, every edge on a half point so it stays sharp in the menu bar.
enum BrimMark {
    static let size = CGSize(width: 20, height: 18)
    static let tick: CGFloat = 1.5

    struct Tick: Equatable {
        var rect: CGRect
        var on: Bool
    }

    /// - Parameters: 0...1 left in each window, nil when it is not known.
    static func ticks(fiveHour: Double?, weekly: Double?) -> [Tick] {
        // An account with its week used up has no 5 hours to spend, whatever that window says; one
        // without a 5-hour window (Codex) has the week to spend.
        let five = weekly == 0 ? 0 : fiveHour ?? weekly
        return row(5, y: 2.5, height: 6.5, filled: lit(five, of: 5))
            + row(7, y: 11, height: 4.5, filled: lit(weekly, of: 7))
    }

    /// Ticks lit for a share: rounded, but anything left lights one and only a full window lights all.
    static func lit(_ share: Double?, of count: Int) -> Int {
        guard let share, share.isFinite, share > 0 else { return 0 }
        return min(count, max(1, Int((min(share, 1) * Double(count)).rounded())))
    }

    private static func row(_ count: Int, y: CGFloat, height: CGFloat, filled: Int) -> [Tick] {
        let pitch = (19.5 - tick) / CGFloat(count - 1)
        return (0..<count).map { index in
            Tick(rect: CGRect(x: 0.25 + CGFloat(index) * pitch, y: y, width: tick, height: height), on: index < filled)
        }
    }
}

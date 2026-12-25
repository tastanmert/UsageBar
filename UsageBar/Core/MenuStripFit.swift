import Foundation

/// Which size the menu bar strip is drawn at. macOS hides an item it finds no room for behind the
/// menu bar's « button (a song playing is enough: its own item takes 75 points), so the strip starts
/// at the largest size and takes a smaller one when that happens. Pure: `BrimMenuStrip` has the sizes, `StatusItemController` sees whether it was hidden.
struct MenuStripFit: Equatable {
    /// How long a hidden width is remembered; after that the larger size is tried again, since the
    /// neighbour that took the room may be gone. Trying costs a blink of the strip.
    static let memory: TimeInterval = 600

    /// The narrowest strip macOS has hidden, and when.
    private(set) var hidden: (width: Double, at: Date)?

    static func == (a: Self, b: Self) -> Bool { a.hidden?.width == b.hidden?.width && a.hidden?.at == b.hidden?.at }

    /// The size to draw at, given the strip's width at each one, largest first.
    func step(widths: [Double], now: Date) -> Int {
        guard let hidden, now.timeIntervalSince(hidden.at) < Self.memory else { return 0 }
        return widths.firstIndex { $0 < hidden.width } ?? max(0, widths.count - 1)
    }

    /// The strip was hidden at `width`. False when the smallest size was hidden too: then room is not
    /// what is missing (a full-screen window covers the menu bar), and the size goes back to the first.
    mutating func wasHidden(width: Double, widths: [Double], now: Date) -> Bool {
        guard let smallest = widths.last, width > smallest else { hidden = nil; return false }
        hidden = (width, now)
        return true
    }

    mutating func forget() { hidden = nil }
}

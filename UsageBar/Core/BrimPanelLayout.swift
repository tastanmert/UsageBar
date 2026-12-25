import CoreGraphics
import Foundation

/// Where the account cards go: how many columns the panel has, which card stands in which, and how
/// far a short column is stretched so every column ends on the same line. Worked out from the
/// accounts themselves, with nothing to choose: a fixed grid left half of a two-column panel empty
/// under a provider with one account (one Claude, three Codex, one Gemini: four rows, three holes).
/// Pure, so tests/brimpanel pins it.
struct BrimCardPacking: Equatable {
    struct Card: Equatable {
        var provider: String
        var height: CGFloat
    }

    /// Card indices, column by column, each read top to bottom.
    var columns: [[Int]]
    /// The tallest column.
    var height: CGFloat
    /// The most any one card grows to bring its column down to `height`.
    var stretch: CGFloat

    static let empty = BrimCardPacking(columns: [], height: 0, stretch: 0)

    // MARK: Sizes

    static let singleColumnWidth: CGFloat = 340
    static let cardWidth: CGFloat = 292
    static let gap: CGFloat = 8
    static let edge: CGFloat = 10
    static let maxColumns = 4
    /// A panel up to this tall is read at a glance; past it another column is worth the width.
    static let comfortable: CGFloat = 470
    /// A card's rows, shared with the view that draws them (BrimPanelView): the line of a limit,
    /// the smaller one of a title, money or a reset, and the least room between two of them.
    static let line: CGFloat = 15, small: CGFloat = 14, rowGap: CGFloat = 6
    static let cardPadding: CGFloat = 11

    /// The panel's width with this many card columns.
    static func panelWidth(columns: Int) -> CGFloat {
        columns <= 1 ? singleColumnWidth
            : 2 * edge + CGFloat(columns) * cardWidth + CGFloat(columns - 1) * gap
    }

    static func cardWidth(columns: Int) -> CGFloat {
        columns <= 1 ? singleColumnWidth - 2 * edge : cardWidth
    }

    var panelWidth: CGFloat { Self.panelWidth(columns: columns.count) }

    /// How far a card may be stretched on screen: all of what this arrangement counted on (five equal
    /// accounts need over 100), with a little over it for a card a line taller than estimated. A card
    /// that grew on its own (a reset being confirmed) does not pull its neighbours past it.
    var stretchLimit: CGFloat { max(96, stretch + 24) }

    // MARK: Choosing

    /// The column count and the arrangement for these cards: the fewest columns that stay
    /// comfortable to read, without stretching cards far and never wider than the screen.
    /// `room` is the height the cards may take before they scroll. `inOrder`: the user moved a card
    /// (Customize), so the panel reads in their order, column after column, even where another
    /// arrangement is shorter; without it a move could change nothing on screen.
    static func best(_ cards: [Card], screenWidth: CGFloat? = nil, room: CGFloat = 900,
                     inOrder: Bool = false) -> BrimCardPacking {
        guard !cards.isEmpty else { return .empty }
        var best: (packing: BrimCardPacking, score: CGFloat)?
        for count in 1...min(maxColumns, cards.count) {
            if count > 1, let screenWidth, panelWidth(columns: count) > screenWidth - 24 { break }
            let packing = pack(cards, columns: count, inOrder: inOrder)
            let score = max(0, packing.height - min(comfortable, room)) + 3 * max(0, packing.height - room)
                + 2 * packing.stretch + 40 * CGFloat(count - 1)
            if best == nil || score < best!.score { best = (packing, score) }
        }
        return best?.packing ?? .empty
    }

    /// The best arrangement in exactly `count` columns: the lowest panel first, then the least
    /// stretching, then a provider's accounts in one column. Cards keep their order inside a column
    /// and columns stand in the order of their first card.
    static func pack(_ cards: [Card], columns count: Int, inOrder: Bool = false) -> BrimCardPacking {
        let count = max(1, min(count, cards.count))
        guard !cards.isEmpty else { return .empty }
        guard count > 1 else { return measured([Array(cards.indices)], cards) }
        if inOrder { return consecutive(cards, count) }
        return cards.count <= 9 ? exhaustive(cards, count) : greedy(cards, count)
    }

    /// Every way to cut the row of cards into `count` columns (4,060 for thirty cards in four).
    private static func consecutive(_ cards: [Card], _ count: Int) -> BrimCardPacking {
        var best: (packing: BrimCardPacking, cost: CGFloat)?
        func cut(_ columns: [[Int]], from start: Int) {
            guard columns.count < count - 1 else {
                let packing = measured(columns + [Array(start..<cards.count)], cards)
                let cost = cost(packing, cards)
                if best == nil || cost < best!.cost - 0.01 { best = (packing, cost) }
                return
            }
            // Every column still to come gets a card.
            for end in (start + 1)...(cards.count - (count - columns.count - 1)) {
                cut(columns + [Array(start..<end)], from: end)
            }
        }
        cut([], from: 0)
        return best!.packing
    }

    private static func measured(_ columns: [[Int]], _ cards: [Card]) -> BrimCardPacking {
        let heights = columns.map { column in
            column.reduce(0) { $0 + cards[$1].height } + gap * CGFloat(max(0, column.count - 1))
        }
        let tallest = heights.max() ?? 0
        let stretch = zip(columns, heights).map { ($0.isEmpty ? 0 : (tallest - $1) / CGFloat($0.count)) }.max() ?? 0
        return BrimCardPacking(columns: columns, height: tallest, stretch: stretch)
    }

    private static func cost(_ packing: BrimCardPacking, _ cards: [Card]) -> CGFloat {
        var seats: [String: Set<Int>] = [:]
        for (column, members) in packing.columns.enumerated() {
            for card in members { seats[cards[card].provider, default: []].insert(column) }
        }
        let splits = seats.values.reduce(0) { $0 + $1.count - 1 }
        return packing.height + packing.stretch + 16 * CGFloat(splits)
    }

    /// Every way to split up to nine cards (at most 7,770), each split tried once.
    private static func exhaustive(_ cards: [Card], _ count: Int) -> BrimCardPacking {
        var seats = Array(repeating: 0, count: cards.count)
        var best: (packing: BrimCardPacking, cost: CGFloat)?
        func place(_ index: Int, used: Int) {
            guard count - used <= cards.count - index else { return }  // every column gets a card
            guard index < cards.count else {
                var columns = Array(repeating: [Int](), count: count)
                for (card, column) in seats.enumerated() { columns[column].append(card) }
                let packing = measured(columns, cards)
                let cost = cost(packing, cards)
                if best == nil || cost < best!.cost - 0.01 { best = (packing, cost) }
                return
            }
            for column in 0...min(used, count - 1) {
                seats[index] = column
                place(index + 1, used: max(used, column + 1))
            }
        }
        place(0, used: 0)
        return best!.packing
    }

    /// Past nine cards: each to the shortest column so far, then single moves and swaps while they help.
    private static func greedy(_ cards: [Card], _ count: Int) -> BrimCardPacking {
        var seats = [Int]()
        var heights = Array(repeating: CGFloat(0), count: count)
        for card in cards {
            let column = heights.indices.min { heights[$0] < heights[$1] }!
            seats.append(column)
            heights[column] += card.height + gap
        }
        func packing(_ seats: [Int]) -> BrimCardPacking? {
            var columns = Array(repeating: [Int](), count: count)
            for (card, column) in seats.enumerated() { columns[column].append(card) }
            guard columns.allSatisfy({ !$0.isEmpty }) else { return nil }
            return measured(columns.sorted { $0[0] < $1[0] }, cards)
        }
        var current = packing(seats)!, currentCost = cost(current, cards)
        for _ in 0..<cards.count {
            var improved = false
            func attempt(_ next: [Int]) {
                guard let candidate = packing(next) else { return }
                let candidateCost = cost(candidate, cards)
                if candidateCost < currentCost - 0.01 {
                    (seats, current, currentCost, improved) = (next, candidate, candidateCost, true)
                }
            }
            for card in cards.indices {
                for column in 0..<count where column != seats[card] {
                    var next = seats; next[card] = column; attempt(next)
                }
                for other in cards.indices where other > card && seats[other] != seats[card] {
                    var next = seats; next.swapAt(card, other); attempt(next)
                }
            }
            if !improved { break }
        }
        return current
    }
}

extension BrimCardPacking.Card {
    /// How tall an account's card stands, from what the account holds: the rows it always shows.
    /// What comes and goes on a card (a failed read, a reset being confirmed) is left out on
    /// purpose, or opening one would send the cards to other columns under the pointer.
    init(_ row: BrimPanelModel.Row) {
        typealias Size = BrimCardPacking
        var height = 2 * Size.cardPadding + 16  // the padding and the name
        let titles = row.groups.count > 1 ? row.groups.count : 0
        let limits = row.groups.isEmpty ? BrimPanelModel.windows(row).count
            : row.groups.reduce(0) { $0 + $1.lines.count }
        height += 9 + CGFloat(limits) * Size.line + CGFloat(titles) * Size.small
            + CGFloat(max(0, limits + titles - 1)) * Size.rowGap
        let money = Self.moneyLines(row)
        if money > 0 { height += 8 + CGFloat(money) * Size.small + CGFloat(money - 1) * 5 }
        let resets = row.resetCredits?.lines.count ?? 0
        if resets > 0 { height += 8 + CGFloat(resets) * Size.small + CGFloat(resets - 1) * 5 }
        self.init(provider: row.provider, height: height)
    }

    /// Lines the credits take: they stand side by side and wrap. A metered Extra usage names two
    /// amounts, which fills a line of its own.
    private static func moneyLines(_ row: BrimPanelModel.Row) -> Int {
        var lines = row.provider == "claude" || row.provider != "gemini" || row.credit != nil || row.colabUnits != nil ? 1 : 0
        if row.provider == "claude", row.credit?.enabled == true, row.credit?.limitCents != nil { lines += 1 }
        return lines + (row.promotions.count + 1) / 2
    }
}

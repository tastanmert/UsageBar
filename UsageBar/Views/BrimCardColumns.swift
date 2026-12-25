import SwiftUI

/// Places the account cards where `BrimCardPacking` says, one subview per card in the accounts'
/// order. Each card is measured at its own height first; a column that ends early has the
/// difference shared out among its cards, so all columns finish on one line.
/// One the user left far shorter keeps its cards as they are (`BrimCardPacking.growth`).
struct BrimCardColumns: Layout {
    let packing: BrimCardPacking
    let cardWidth: CGFloat

    func makeCache(subviews: Subviews) -> [CGFloat] { heights(subviews) }

    func updateCache(_ cache: inout [CGFloat], subviews: Subviews) { cache = heights(subviews) }

    private func heights(_ subviews: Subviews) -> [CGFloat] {
        subviews.map { $0.sizeThatFits(ProposedViewSize(width: cardWidth, height: nil)).height }
    }

    private func columnHeight(_ column: [Int], _ heights: [CGFloat]) -> CGFloat {
        column.reduce(0) { $0 + (heights.indices.contains($1) ? heights[$1] : 0) }
            + BrimCardPacking.gap * CGFloat(max(0, column.count - 1))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout [CGFloat]) -> CGSize {
        let count = CGFloat(packing.columns.count)
        return CGSize(width: count * cardWidth + max(0, count - 1) * BrimCardPacking.gap,
                      height: packing.columns.map { columnHeight($0, cache) }.max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout [CGFloat]) {
        let tallest = packing.columns.map { columnHeight($0, cache) }.max() ?? 0
        for (index, column) in packing.columns.enumerated() where !column.isEmpty {
            let slack = (tallest - columnHeight(column, cache)) / CGFloat(column.count)
            let stretch = packing.growth(slack)
            var y = bounds.minY
            for card in column where subviews.indices.contains(card) {
                let height = cache[card] + stretch
                subviews[card].place(at: CGPoint(x: bounds.minX + CGFloat(index) * (cardWidth + BrimCardPacking.gap), y: y),
                                     anchor: .topLeading,
                                     proposal: ProposedViewSize(width: cardWidth, height: height))
                y += height + BrimCardPacking.gap
            }
        }
    }
}

/// Gives its one subview the height it asks for, up to `room`; past that it proposes `room`, which
/// is what makes a `ViewThatFits` inside pick its scrolling half. In the layout itself rather than
/// from a measured height kept in state: that took a second pass, and the panel opened at one size
/// and jumped to another.
struct BrimRoomCap: Layout {
    let room: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: room)) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
    }
}

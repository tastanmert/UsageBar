import SwiftUI

/// A limit's line: the track, what is left (or used) of it, and the notch where the time stands.
/// Shared by the panel and the desktop widget; the geometry is `BrimGauge`'s.
struct BrimGaugeView: View {
    let gauge: BrimGauge
    var style: BrimGaugeStyle = .notch
    /// Pieces for `.segments`: 5 hours or 7 days.
    var parts = 5
    let track: Color
    let fill: Color
    let ink: Color
    let accent: Color
    var thickness: CGFloat = 3
    static let height: CGFloat = 9

    var body: some View {
        Canvas { context, size in
            switch style {
            case .notch: notched(context, size)
            case .segments: segmented(context, size)
            case .numbers: break
            }
        }
        .frame(height: style == .numbers ? 0 : Self.height)
        .accessibilityHidden(true)
    }

    private func bar(_ from: CGFloat, _ to: CGFloat, _ size: CGSize, radius: CGFloat? = nil) -> Path {
        Path(roundedRect: CGRect(x: from, y: (size.height - thickness) / 2, width: to - from, height: thickness),
             cornerRadius: radius ?? thickness / 2)
    }

    private func notched(_ context: GraphicsContext, _ size: CGSize) {
        let line = gauge.line(width: size.width, thickness: thickness)
        var bars = context
        if let cut = line.cut {
            bars.clip(to: Path(CGRect(x: cut.lowerBound, y: 0, width: BrimGauge.cutWidth, height: size.height)),
                      options: .inverse)
        }
        bars.fill(bar(0, size.width, size), with: .color(track))
        if line.fillEnd > 0 { bars.fill(bar(0, line.fillEnd, size), with: .color(fill)) }
        guard let x = line.notchX else { return }
        let width: CGFloat = gauge.behind ? 2 : 1.5
        context.fill(Path(roundedRect: CGRect(x: x - width / 2, y: 0.5, width: width, height: size.height - 1),
                          cornerRadius: width / 2),
                     with: .color(gauge.behind ? accent : ink.opacity(0.5)))
    }

    private func segmented(_ context: GraphicsContext, _ size: CGSize) {
        for piece in gauge.pieces(parts, width: size.width) {
            context.fill(bar(piece.range.lowerBound, piece.range.upperBound, size, radius: 1), with: .color(track))
            guard piece.fill > 0 else { continue }
            let end = piece.range.lowerBound + (piece.range.upperBound - piece.range.lowerBound) * piece.fill
            context.fill(bar(piece.range.lowerBound, end, size, radius: 1), with: .color(fill))
        }
    }
}

/// Items side by side, wrapping to the next line where they no longer fit.
struct BrimFlow: Layout {
    var spacing: CGFloat = 16
    var lineSpacing: CGFloat = 5

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let lines = lines(subviews, width: proposal.width ?? .infinity)
        let height = lines.reduce(0) { $0 + $1.height } + lineSpacing * CGFloat(max(0, lines.count - 1))
        return CGSize(width: proposal.width ?? lines.map(\.width).max() ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for line in lines(subviews, width: bounds.width) {
            var x = bounds.minX
            for index in line.members {
                let size = fitted(subviews[index], bounds.width)
                subviews[index].place(at: CGPoint(x: x, y: y + line.height / 2), anchor: .leading,
                                      proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += line.height + lineSpacing
        }
    }

    private struct Line { var members: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    /// An item wider than the whole line is held to it, and truncates its own text.
    private func fitted(_ view: LayoutSubview, _ width: CGFloat) -> CGSize {
        let ideal = view.sizeThatFits(.unspecified)
        return ideal.width <= width ? ideal : view.sizeThatFits(ProposedViewSize(width: width, height: nil))
    }

    private func lines(_ subviews: Subviews, width: CGFloat) -> [Line] {
        var lines = [Line()]
        for index in subviews.indices {
            let size = fitted(subviews[index], width)
            let last = lines[lines.count - 1]
            if !last.members.isEmpty, last.width + spacing + size.width > width { lines.append(Line()) }
            let line = lines.count - 1
            lines[line].width += (lines[line].members.isEmpty ? 0 : spacing) + size.width
            lines[line].height = max(lines[line].height, size.height)
            lines[line].members.append(index)
        }
        return lines.filter { !$0.members.isEmpty }
    }
}

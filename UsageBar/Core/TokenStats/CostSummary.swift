import Foundation

enum CostFormat {
    static func dollars(_ value: Double) -> String { costDollars(value) }

    /// The change against the previous window, e.g. "+12%", or nil when there is nothing to compare.
    static func change(_ cost: Double, previous: Double?) -> String? {
        guard let previous else { return nil }
        guard previous > 0.005 else { return cost > 0 ? L("New") : nil }
        return CostChange.percentLabel(Int(((cost - previous) / previous * 100).rounded()))
    }
}

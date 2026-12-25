import SwiftUI
import WidgetKit

/// The panel's lines on the desktop. Small: the account with the most to spend, its tighter limit
/// large. Medium and large: one row per account, the name on the left, the 5-hour and weekly
/// figures in fixed columns, each over its line; four accounts on one side of medium or eight on
/// two, twice that on large, so no account drops off while half the widget is empty.
struct AccountsWidgetView: View {
    let entry: SnapshotEntry
    /// Offscreen renders only: WidgetKit sets the family itself.
    var familyOverride: WidgetFamily? = nil
    @Environment(\.widgetFamily) private var environmentFamily
    @Environment(\.colorScheme) private var scheme
    private var family: WidgetFamily { familyOverride ?? environmentFamily }

    /// Accounts one column holds.
    private var perColumn: Int { family == .systemMedium ? 4 : 8 }

    var body: some View {
        if let snapshot = entry.snapshot, !snapshot.accounts.isEmpty {
            if family == .systemSmall, let account = snapshot.roomiest { single(account, snapshot) } else { content(snapshot) }
        } else {
            Text(String(localized: "Open UsageBar to see your accounts."))
                .font(.caption).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    private func content(_ snapshot: WidgetSnapshot) -> some View {
        let accounts = Array(snapshot.ordered.prefix(2 * perColumn))
        // The second column only once the first is full; the longer half stands first.
        let split = accounts.count > perColumn ? (accounts.count + 1) / 2 : accounts.count
        let halves = [Array(accounts.prefix(split)), Array(accounts.dropFirst(split))].filter { !$0.isEmpty }
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(verbatim: "UsageBar").font(.caption.weight(.semibold))
                Spacer()
                if let generated = snapshot.generatedAt {
                    Text(generated, style: .time).font(.caption2).foregroundStyle(.tertiary)
                }
            }
            .foregroundStyle(.secondary)
            HStack(alignment: .top, spacing: 16) {
                ForEach(halves.indices, id: \.self) { index in
                    VStack(alignment: .leading, spacing: 0) {
                        titles(narrow: halves.count > 1)
                        ForEach(halves[index]) { account in
                            row(account, snapshot, narrow: halves.count > 1)
                                // The rows share the height they are given, so a short list fills it.
                                .frame(maxHeight: 56)
                        }
                        // Keeps a row of the shorter half level with its neighbour.
                        ForEach(halves[index].count..<split, id: \.self) { _ in
                            Color.clear.frame(maxHeight: 56)
                        }
                    }
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    // MARK: Small

    private func single(_ account: WidgetSnapshot.Account, _ snapshot: WidgetSnapshot) -> some View {
        let limit = account.tightest
        return VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: account.label).font(.system(size: 13, weight: .semibold)).lineLimit(1)
            Spacer(minLength: 4)
            Text(verbatim: limit.map { percent($0.remaining, used: snapshot.used) } ?? "–")
                .font(.system(size: 34, weight: .medium)).monospacedDigit()
                .foregroundStyle(limit.map { ink($0.remaining) } ?? .secondary)
                .lineLimit(1).minimumScaleFactor(0.7)
            line(limit?.remaining, resetsAt: limit?.resetsAt, weekly: limit?.weekly ?? false, snapshot, thickness: 4)
                .padding(.top, 6)
            HStack(spacing: 4) {
                Text(limit?.weekly == true ? String(localized: "Weekly") : String(localized: "5h"))
                Spacer(minLength: 0)
                if let left = timeLeft(limit?.resetsAt) { Text(verbatim: left).monospacedDigit() }
            }
            .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            .padding(.top, 7)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: Rows

    private func figureWidth(_ narrow: Bool) -> CGFloat { narrow ? 42 : 72 }

    private func titles(narrow: Bool) -> some View {
        HStack(spacing: narrow ? 8 : 14) {
            Spacer(minLength: 0)
            Text(String(localized: "5h")).frame(width: figureWidth(narrow))
            Text(String(localized: "Weekly")).frame(width: figureWidth(narrow))
        }
        .font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
    }

    private func row(_ account: WidgetSnapshot.Account, _ snapshot: WidgetSnapshot, narrow: Bool) -> some View {
        HStack(spacing: narrow ? 8 : 14) {
            Text(verbatim: account.label).font(.caption).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            meter(account.sessionRemaining, account.sessionResetsAt, weekly: false, snapshot)
                .frame(width: figureWidth(narrow))
            meter(account.weeklyRemaining, account.weeklyResetsAt, weekly: true, snapshot)
                .frame(width: figureWidth(narrow))
        }
    }

    private func meter(_ remaining: Double?, _ resetsAt: Date?, weekly: Bool, _ snapshot: WidgetSnapshot) -> some View {
        VStack(spacing: 1) {
            Text(verbatim: remaining.map { percent($0, used: snapshot.used) } ?? "–")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(remaining.map(ink) ?? .secondary)
            line(remaining, resetsAt: resetsAt, weekly: weekly, snapshot)
        }
    }

    // MARK: Pieces

    private func line(_ remaining: Double?, resetsAt: Date?, weekly: Bool, _ snapshot: WidgetSnapshot,
                      thickness: CGFloat = 3) -> some View {
        let accent = snapshot.accent.flatMap(BrimAccent.init) ?? .blue
        return BrimGaugeView(
            gauge: BrimGauge(remaining: remaining, timeLeft: resetsAt?.timeIntervalSince(entry.date),
                             length: weekly ? BrimGauge.week : BrimGauge.fiveHours, used: snapshot.used),
            track: .primary.opacity(0.18), fill: remaining.map(fill) ?? .clear, ink: .primary,
            accent: rgb(scheme == .dark ? accent.dark : accent.light), thickness: thickness)
    }

    private func percent(_ remaining: Double, used: Bool) -> String {
        ((used ? 100 - remaining : remaining) / 100).formatted(.percent.precision(.fractionLength(0)))
    }

    /// The panel's levels: orange at 30 and under, red under 10.
    private func ink(_ remaining: Double) -> Color {
        remaining < 10 ? rgb(scheme == .dark ? 0xFF8B6B : 0xB5320F)
            : remaining <= 30 ? rgb(scheme == .dark ? 0xFFB65E : 0x9A4C00) : .primary
    }

    private func fill(_ remaining: Double) -> Color {
        remaining < 10 ? rgb(scheme == .dark ? 0xFF8B6B : 0xE0633C)
            : remaining <= 30 ? rgb(scheme == .dark ? 0xFFB65E : 0xE8982F) : .primary.opacity(0.8)
    }

    private func rgb(_ hex: UInt32) -> Color {
        Color(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
              blue: Double(hex & 0xFF) / 255)
    }

    /// "2 sa 6 dk", "3 g 7 sa": the two largest units, as the panel counts them.
    private func timeLeft(_ date: Date?) -> String? {
        guard let seconds = date?.timeIntervalSince(entry.date), seconds > 0 else { return nil }
        let minutes = Int((seconds / 60).rounded(.up))
        let turkish = Bundle.main.preferredLocalizations.first == "tr"
        let (day, hour, minute, space) = turkish ? ("g", "sa", "dk", " ") : ("d", "h", "m", "")
        let parts = minutes >= 1440 ? [(minutes / 1440, day), (minutes % 1440 / 60, hour)]
            : [(minutes / 60, hour), (minutes % 60, minute)]
        return parts.filter { $0.0 > 0 }.map { "\($0.0)\(space)\($0.1)" }.joined(separator: " ")
    }
}

import SwiftUI

/// What the panel's buttons do. Closures, so the view knows nothing about the app's stores. To see
/// the panel with fixtures, launch a Debug build with `-UsageBarDemoData YES -UsageBarPopoverCapture YES`.
struct BrimPanelActions {
    var refresh: () -> Void = {}
    var openSettings: () -> Void = {}
    var addAccount: () -> Void = {}
    /// Opening a reset line (account, kind, grant): consent for Claude in either mode;
    /// Codex explains the live-mode requirement when mirroring.
    var openReset: ((String, BrimPanelModel.ResetKind, String?) -> Void)? = nil
    /// Another kind on the open card.
    var chooseReset: (BrimPanelModel.ResetKind) -> Void = { _ in }
    var cancelReset: () -> Void = {}
    /// The card's "Use reset". nil: the button shows disabled.
    var useReset: (() -> Void)? = nil
    /// A card's "Sign in again" for an account whose login was refused. nil: no button.
    var signIn: ((String) -> Void)? = nil
    /// Copy a picture of the accounts to the clipboard. nil: no button.
    var copyImage: (() -> Void)? = nil
    /// Open a provider's status page from its incident line.
    var openStatusPage: (URL) -> Void = { _ in }
}

/// The UsageBar menu bar panel: a header (mark, name, update time, copy, refresh, settings), one
/// short line when the numbers are old or unreadable, and a card per account. `BrimCardPacking`
/// says how many columns and which card goes where, so the columns end together and no slot stays
/// empty. As tall as its content, the accounts scroll once they would not fit `maxHeight`.
struct BrimPanelView: View {
    let model: BrimPanelModel
    var used = false
    var actions = BrimPanelActions()
    var maxHeight: CGFloat = 900
    /// The width of the screen the panel is on; caps the card columns. nil: no cap.
    var screenWidth: CGFloat? = nil
    var onContentSize: ((CGSize) -> Void)? = nil
    /// The open confirm card: which account, which kind.
    var prompt: (accountID: String, kind: BrimPanelModel.ResetKind)? = nil
    /// A round the user asked for is running (`UsageStore.isUserRefreshing`): the button spins.
    var refreshing = false
    /// The Usage tab's content for a width and the height it may take (BrimUsageView). nil: no
    /// tab switch, the accounts only (screenshots render the panel without the token scan).
    var usageContent: ((_ width: CGFloat, _ maxHeight: CGFloat) -> AnyView)? = nil
    /// Providers whose status page reports an incident (ServiceStatusStore), one line each.
    var incidents: [BrimServiceIncident] = []
    /// A picture for the clipboard: no header buttons.
    var snapshotMode = false

    enum Tab: String { case accounts, usage }
    @AppStorage("brimPanelTab") private var tabRaw = Tab.accounts.rawValue
    private var tab: Tab { usageContent == nil ? .accounts : Tab(rawValue: tabRaw) ?? .accounts }

    @Environment(\.colorScheme) private var scheme
    /// Clicked and the round has not started yet: the button answers at once, not when the
    /// store's Task gets to run.
    @State private var refreshRequested = false
    /// The clicked round just ended: a check for a moment, so "it did refresh" is visible.
    @State private var refreshDone = false
    /// The store reported a round running since the click. State, not `refreshing`: a closure
    /// would read the copy of `refreshing` taken at click time.
    @State private var refreshSeenRunning = false
    /// The header with no notice under it, until the first layout reports the real height.
    @State private var chromeTop: CGFloat = 44

    private var theme: BrimTheme { .of(scheme) }
    private var words: BrimPanelText { BrimPanelText(localize: L) }
    private var rows: [BrimPanelModel.Row] { model.groups.flatMap(\.rows) }
    /// The height the accounts may take before they scroll.
    private var room: CGFloat { max(160, maxHeight - chromeTop) }
    private var packing: BrimCardPacking {
        .best(rows.map(BrimCardPacking.Card.init), screenWidth: screenWidth, room: room)
    }
    private func width(_ packing: BrimCardPacking) -> CGFloat {
        let accounts = model.body == .accounts ? packing.panelWidth : BrimCardPacking.singleColumnWidth
        return tab == .usage ? max(accounts, Self.usageWidth) : accounts
    }
    static let usageWidth: CGFloat = 600

    var body: some View {
        let packing = packing
        let width = width(packing)
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                header
                banner
            }
            .background(measure { chromeTop = $0 })
            if tab == .usage, let usageContent {
                usageContent(width, max(200, maxHeight - chromeTop - 140))
            } else {
                accountsArea(packing)
            }
        }
        .frame(width: width)
        .fixedSize(horizontal: false, vertical: true)
        .background(theme.surface)
        .foregroundStyle(theme.text)
        .font(.system(size: 13))
        .monospacedDigit()
        .background(GeometryReader { proxy in
            Color.clear
                .onAppear { onContentSize?(proxy.size) }
                .onChange(of: proxy.size) { _, size in onContentSize?(size) }
        })
    }

    private func measure(_ write: @escaping (CGFloat) -> Void) -> some View {
        GeometryReader { proxy in
            Color.clear
                .onAppear { write(proxy.size.height) }
                .onChange(of: proxy.size.height) { _, height in write(height) }
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 6) {
            BrimCupMark(fill: model.glyph.fiveHourFill, weeklyFill: model.glyph.weeklyFill,
                        ink: theme.text, liquid: theme.accentFill, dimmed: model.glyph.dashed)
                .frame(width: 18, height: 18)
            // The name and the tab words never wrap: on the one-column panel (400pt) a squeezed
            // header broke them a letter per line. What gives way is the update time below.
            Text(verbatim: "UsageBar").font(.system(size: 15, weight: .semibold)).padding(.leading, 2)
                .lineLimit(1).fixedSize()
            if usageContent != nil {
                tabSwitch.padding(.leading, 6).fixedSize()
            } else {
                Text(L(used ? "Used" : "Remaining")).font(.system(size: 11)).foregroundStyle(theme.text2)
                    .lineLimit(1).fixedSize()
            }
            Spacer(minLength: 8)
            if tab == .accounts, let updated = model.updated {
                // "Updated 18:48" where it fits, the time alone where it does not, nothing on a
                // header too narrow even for that.
                ViewThatFits(in: .horizontal) {
                    Text(String(format: L("Updated %@"), updated)).lineLimit(1).fixedSize()
                    Text(verbatim: updated).lineLimit(1).fixedSize()
                    Color.clear.frame(width: 0, height: 0)
                }
                .font(.system(size: 11)).foregroundStyle(theme.text2)
                .help(String(format: L("Updated %@"), updated))
            }
            if !snapshotMode {
                headerButtons
            }
        }
        .padding(EdgeInsets(top: 10, leading: 16, bottom: 8, trailing: snapshotMode ? 16 : 8))
    }

    @ViewBuilder private var headerButtons: some View {
            if tab == .accounts, let copyImage = actions.copyImage {
                CopyImageButton(theme: theme, action: copyImage)
            }
            refreshButton
            iconButton("gearshape", label: L("Settings"), action: actions.openSettings)
    }

    /// Accounts (remaining or used, as Settings has it) and Usage, as two quiet words; the chosen
    /// one in the text colour on a soft fill.
    private var tabSwitch: some View {
        HStack(spacing: 2) {
            ForEach([(Tab.accounts, L(used ? "Used" : "Remaining")), (Tab.usage, L("Usage"))], id: \.0) { item in
                Button { tabRaw = item.0.rawValue } label: {
                    Text(item.1).font(.system(size: 11, weight: tab == item.0 ? .medium : .regular))
                        .foregroundStyle(tab == item.0 ? theme.text : theme.text2)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(tab == item.0 ? theme.mutedFill.opacity(0.6) : .clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// Spins while a clicked round runs, never for the timer's own, and shows a check for a moment
    /// after it ends. A click during the timer's round still counts (the store reads what that round
    /// has not, right behind it); a second click on the same request does nothing.
    private var refreshButton: some View {
        let busy = refreshing || refreshRequested
        return Button {
            guard !refreshRequested else { return }
            refreshDone = false
            refreshRequested = true
            refreshSeenRunning = refreshing
            actions.refresh()
            // A round that never reports itself running (demo fixtures, a store that returned at
            // once) must not leave the spinner up.
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                if refreshRequested && !refreshSeenRunning { finishRefresh() }
            }
        } label: {
            Group {
                if busy {
                    ProgressView().controlSize(.small).scaleEffect(0.75)
                } else if refreshDone {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(theme.accent)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(theme.text2)
                }
            }
            .frame(width: 26, height: 26)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(busy ? L("Refreshing…") : L("Refresh now"))
        .accessibilityLabel(busy ? L("Refreshing…") : L("Refresh now"))
        .onChange(of: refreshing) { was, now in
            if now && refreshRequested { refreshSeenRunning = true }
            if was && !now && refreshRequested { finishRefresh() }
        }
    }

    private func finishRefresh() {
        refreshRequested = false
        refreshDone = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { refreshDone = false }
    }

    private func iconButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(theme.text2)
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }

    // MARK: Banner

    @ViewBuilder private var banner: some View {
        switch model.banner {
        case .unavailable:
            notice(symbol: "exclamationmark.triangle", tint: theme.critical,
                   text: L("Usage data unavailable."))
        case .stale(let minutes):
            notice(symbol: "clock", tint: theme.warn, text: words.stale(minutes))
        case .offline(let last):
            notice(symbol: "wifi.slash", tint: theme.warn, text: words.offline(last))
        case nil:
            EmptyView()
        }
        ForEach(incidents) { incident in
            BrimIncidentLine(incident: incident, theme: theme, open: { actions.openStatusPage(incident.site) })
        }
    }

    /// One short line, the icon carrying the colour.
    private func notice(symbol: String, tint: Color, text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol).font(.system(size: 11)).foregroundStyle(tint)
            Text(text).font(.system(size: 12)).foregroundStyle(theme.text2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(EdgeInsets(top: 0, leading: 16, bottom: 8, trailing: 16))
    }

    // MARK: Accounts

    @ViewBuilder private func accountsArea(_ packing: BrimCardPacking) -> some View {
        switch model.body {
        case .accounts:
            let cardWidth = BrimCardPacking.cardWidth(columns: packing.columns.count)
            let content = BrimCardColumns(packing: packing, cardWidth: cardWidth) {
                ForEach(rows) { row in card(row) }
            }
            .padding(EdgeInsets(top: 2, leading: BrimCardPacking.edge, bottom: BrimCardPacking.edge,
                                trailing: BrimCardPacking.edge))
            BrimRoomCap(room: room) {
                ViewThatFits(in: .vertical) {
                    content
                    ScrollView(.vertical) { content }
                }
            }
        case .loading:
            emptyState(L("Reading usage…"))
        case .noData:
            emptyState(L("No usage data yet."))
        case .noAccounts:
            VStack(spacing: 0) {
                emptyState(L("No accounts yet."))
                // A fresh install that closed the welcome window still has a way in.
                Button(L("Add account"), action: actions.addAccount)
                    .controlSize(.small)
                    .padding(.bottom, 20)
            }
        }
    }

    private func emptyState(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(theme.text2)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
            .padding(EdgeInsets(top: 24, leading: 16, bottom: 24, trailing: 16))
    }

    /// A card asking for a sign-in stays at full strength: its button is the thing to read.
    private func dimmed(_ row: BrimPanelModel.Row) -> Double {
        (model.dimmed || row.heldOver) && !row.needsSignIn ? 0.55 : 1
    }

    /// The windows a card shows: 5 hours only when the account reports one (Codex does not), weekly
    /// always, the model window when there is one.
    private func windows(_ row: BrimPanelModel.Row) -> [(BrimPanelModel.Window, BrimPanelModel.Cell, BrimPanelModel.ResetTime?)] {
        BrimPanelModel.windows(row)
    }

    /// One line of a card's limits: a model family's name, or a window with its meter.
    private enum LimitLine {
        case title(String)
        case window(BrimPanelModel.Window, BrimPanelModel.Cell, BrimPanelModel.ResetTime?, BrimPanelModel.WindowSpend?)
    }

    /// The card's limits: the provider's own groups when it reports them (Gemini: a title per
    /// model family, then its 5-hour and weekly rows; no title when there is only one family, the
    /// card's name already says whose limits these are), otherwise model, 5 hours and weekly.
    private func limitLines(_ row: BrimPanelModel.Row) -> [LimitLine] {
        guard !row.groups.isEmpty else {
            return windows(row).map { .window($0.0, $0.1, $0.2, spend(row, $0.0)) }
        }
        return row.groups.flatMap { group in
            (row.groups.count > 1 ? [LimitLine.title(group.name)] : [])
                + group.lines.map { .window($0.window, $0.cell, $0.reset, nil) }
        }
    }

    private func limits(_ row: BrimPanelModel.Row) -> some View {
        ForEach(Array(limitLines(row).enumerated()), id: \.offset) { index, line in
            if index > 0 { Spacer(minLength: 9) }
            switch line {
            case .title(let name):
                Text(verbatim: name)
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(theme.text3)
                    .lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
            case .window(let window, let cell, let reset, let spend):
                windowRow(window, cell, reset, spend: spend)
            }
        }
    }

    private func percent(_ cell: BrimPanelModel.Cell) -> String {
        cell.displayed(used: used, format: BrimPanelModel.Format(locale: Locale(identifier: AppLocale.identifier))).percentText
    }

    // MARK: Cards

    /// One flat stack with a flexible gap between every two lines: when the card is stretched to
    /// its column's end (BrimCardColumns) the room is shared by all of them, none left at the bottom.
    private func card(_ row: BrimPanelModel.Row) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                BrimProviderMark(provider: row.provider)
                nameText(row)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                statusMark(row)
            }
            Spacer(minLength: 10)
            limits(row)
            extras(row)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.surface2, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(theme.hairline, lineWidth: 0.5))
        .opacity(dimmed(row))
        .help(row.name)
    }

    /// Under the limits: money, a failed read, resets. Each part brings its own gap, so a part
    /// with nothing to say leaves none behind.
    @ViewBuilder private func extras(_ row: BrimPanelModel.Row) -> some View {
        // Gemini shows the balance when the CLI reports it.
        if row.provider != "gemini" || row.credit != nil {
            Spacer(minLength: 10)
            creditRow(row)
        }
        if let units = row.colabUnits {
            Spacer(minLength: 10)
            colabRow(units)
        }
        if row.needsSignIn || row.refreshFailed {
            Spacer(minLength: 10)
            refreshFailure(row)
        }
        if hasResetArea(row) {
            Spacer(minLength: 12)
            resetArea(row)
        }
    }

    /// Whether `resetArea` draws anything for this account.
    private func hasResetArea(_ row: BrimPanelModel.Row) -> Bool {
        prompt?.accountID == row.id || row.resetUse != nil || row.resetUnknown == .loginExpiring
            || row.hasNoResetCredits || row.resetCredits?.note == .loginExpiring
            || row.resetCredits?.lines.isEmpty == false
    }

    /// Label bold, then the plan and (for duplicate labels) the home folder, wrapping as one text.
    private func nameText(_ row: BrimPanelModel.Row) -> Text {
        let facts = [row.plan, row.home].compactMap { $0 }.joined(separator: " · ")
        let name = Text(verbatim: row.label).font(.system(size: 13, weight: .semibold))
        guard !facts.isEmpty else { return name }
        return name + Text(verbatim: "  " + facts).font(.system(size: 12)).foregroundColor(theme.text2)
    }

    /// A small dot: orange-red at or near a limit, amber when low, teal on the account with the
    /// most left. Nothing otherwise.
    @ViewBuilder private func statusMark(_ row: BrimPanelModel.Row) -> some View {
        let levels = windows(row).compactMap(\.1.level)
        if row.refreshFailed {
            dot(theme.warnFill, label: row.serverHoldUntil != nil ? row.refreshFailureTitle : failureHelp(row))
        } else if levels.contains(where: { $0 == .limit || $0 == .critical }) {
            dot(theme.criticalFill, label: L("Near the limit"))
        } else if levels.contains(.low) {
            dot(theme.warnFill, label: L("Running low"))
        }
    }

    private func dot(_ color: Color, label: String) -> some View {
        Circle().fill(color).frame(width: 7, height: 7)
            .help(label)
            .accessibilityLabel(label)
    }

    private func windowLabel(_ window: BrimPanelModel.Window) -> some View {
        Text(words.window(window))
            .font(.system(size: 12)).foregroundStyle(theme.text2)
            .lineLimit(1).fixedSize()
            .frame(minWidth: 56, alignment: .leading)
    }

    private func meter(_ cell: BrimPanelModel.Cell, height: CGFloat) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(theme.mutedFill)
                Capsule().fill(theme.barFill(cell.level))
                    .frame(width: max(cell.displayed(used: used).fill > 0 ? height : 0, proxy.size.width * cell.displayed(used: used).fill))
            }
        }
        .frame(height: height)
        .opacity(cell.remaining == nil ? 0.5 : 1)
    }

    private func percentText(_ cell: BrimPanelModel.Cell, size: CGFloat) -> some View {
        Text(percent(cell))
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(cell.remaining == nil ? theme.text3 : theme.ink(cell.level))
            .lineLimit(1).fixedSize()
            .frame(minWidth: 38, alignment: .trailing)
    }

    private func windowHelp(_ window: BrimPanelModel.Window, _ reset: BrimPanelModel.ResetTime?) -> String {
        guard let reset else { return words.window(window) }
        return words.window(window) + " · " + String(format: L("resets %@"), reset.clock)
    }

    private func spend(_ row: BrimPanelModel.Row, _ window: BrimPanelModel.Window) -> BrimPanelModel.WindowSpend? {
        let key: String
        switch window {
        case .fiveHour: key = "five_hour"
        case .weekly: key = "seven_day"
        case .model: key = "seven_day_fable"
        }
        return row.windowSpend[key]
    }

    private var creditFormat: BrimPanelModel.Format {
        BrimPanelModel.Format(locale: Locale(identifier: AppLocale.identifier))
    }

    /// Fixed widths keep every account's meter aligned, independent of its credit text.
    private enum UsageColumn {
        /// Wide enough for the longest label in every language ("Extra usage", "Org kredisi").
        static let label: CGFloat = 74
        /// Fits "%100" and a credit amount such as "$100,00" in the same weight, so the money rows
        /// line up with the percentages above them.
        static let percent: CGFloat = 60
        static let countdown: CGFloat = 70
        static let gap: CGFloat = 6
        static let credit = percent + gap + countdown
    }

    private func usageLabel(_ label: String) -> some View {
        Text(label).font(.system(size: 12)).foregroundStyle(theme.text2)
            .lineLimit(1)
            .frame(width: UsageColumn.label, alignment: .leading)
    }


    private func windowRow(_ window: BrimPanelModel.Window, _ cell: BrimPanelModel.Cell,
                               _ reset: BrimPanelModel.ResetTime?, spend: BrimPanelModel.WindowSpend? = nil) -> some View {
        VStack(alignment: .trailing, spacing: 3) {
            HStack(spacing: UsageColumn.gap) {
                usageLabel(words.window(window))
                meter(cell, height: 4).frame(maxWidth: .infinity)
                Text(percent(cell))
                    .font(.system(size: 13, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(cell.remaining == nil ? theme.text3 : theme.ink(cell.level))
                    .lineLimit(1)
                    .frame(width: UsageColumn.percent, alignment: .trailing)
                Text(reset.map(words.resetShort) ?? "")
                    .font(.system(size: 11)).monospacedDigit().foregroundStyle(theme.text2)
                    .lineLimit(1)
                    .frame(width: UsageColumn.countdown, alignment: .trailing)
            }
            if let spend {
                Text(spend.text(used: used, format: creditFormat))
                    .font(.system(size: 11)).monospacedDigit().foregroundStyle(theme.text2)
                    .lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .help(windowHelp(window, reset))
        .accessibilityElement(children: .combine)
    }

    /// A money row in the same columns as a window row: the amount where the percentage is, in its
    /// font and weight, and what follows it ("11 Dec", "Off") where the reset time is. `value` is
    /// split at its first " · ", which is how every credit text joins its amount to the rest.
    private func creditGrid<Bar: View>(label: String, value: String, warning: Bool = false,
                                       @ViewBuilder bar: () -> Bar) -> some View {
        let parts = value.components(separatedBy: " · ")
        let amount = parts.first ?? value
        let detail = parts.dropFirst().joined(separator: " · ")
        return HStack(spacing: UsageColumn.gap) {
            usageLabel(label)
            bar().frame(maxWidth: .infinity)
            Text(amount)
                .font(.system(size: 13, weight: .semibold)).monospacedDigit()
                .foregroundStyle(warning ? theme.warn : amount == "–" ? theme.text3 : theme.text)
                .lineLimit(1).fixedSize()
                .frame(minWidth: UsageColumn.percent, alignment: .trailing)
            Text(detail)
                .font(.system(size: 11)).monospacedDigit()
                .foregroundStyle(warning ? theme.warn : theme.text2)
                .lineLimit(1).truncationMode(.tail)
                // Usually a date or "Off", which fit; a longer state ("Credit limit reached")
                // takes room from the bar rather than being cut.
                .frame(minWidth: UsageColumn.countdown, alignment: .trailing)
                .layoutPriority(1)
        }
        .accessibilityElement(children: .combine)
    }

    private func creditRow(_ row: BrimPanelModel.Row) -> some View {
        let label = row.provider == "gemini" ? L("AI credits") : (row.credit?.codex != nil ? L("Credit") : L("Extra usage"))
        // The label names the unit, so a credit balance is its number alone, like the Colab units.
        let balance = row.credit?.codex.flatMap { $0.unlimited ? nil : $0.balance }.map(creditFormat.number)
        return VStack(alignment: .leading, spacing: 9) {
            if row.provider == "claude" { consoleRows(row) }
            creditGrid(label: label,
                       value: balance ?? row.credit?.tableText(used: used, format: creditFormat, localize: L) ?? "–",
                       warning: row.credit?.spendLimitReached == true) {
                // A disabled or unmetered credit still gets its track, empty, so every row lines up.
                meter(BrimPanelModel.cell(row.credit?.remainingPercent(), format: creditFormat), height: 4)
            }
            .opacity(row.creditHeldOver && !row.heldOver ? 0.48
                     : row.credit?.enabled == false && row.credit?.spendLimitReached != true ? 0.65 : 1)
            ForEach(Array(row.promotions.enumerated()), id: \.offset) { _, promo in
                let amount = promo.text(format: creditFormat, localize: L)
                creditGrid(label: L("Promotion"),
                           value: [amount, promo.expiresIn].compactMap { $0 }.joined(separator: " · ")) {
                    Color.clear.frame(height: 4)
                }
                .help([amount, promo.expiresIn.map { String(format: L("expires in %@"), $0) }]
                    .compactMap { $0 }.joined(separator: " · "))
            }
        }
    }

    private func colabRow(_ units: Double) -> some View {
        // The label names the unit; the number alone fits the column.
        creditGrid(label: L("Colab units"), value: creditFormat.number(units)) {
            meter(BrimPanelModel.cell(nil, format: creditFormat), height: 4)
        }
    }

    /// This account's Console organization credits, above its Extra usage row: the prepaid balance
    /// (with the soonest expiry) and a bar of this month's tier limit left, or a "Connect" /
    /// "Reconnect" link that opens that account's own Console sign-in. A failed refresh leaves the
    /// last reading dimmed. Reads ConsoleCreditsStore, which keeps one state per account.
    @ViewBuilder private func consoleRows(_ row: BrimPanelModel.Row) -> some View {
        let store = ConsoleCreditsStore.shared
        let display = ConsoleAccounts.display(
            state: store.state(for: row.id), mismatch: store.isDifferentAccount(row.id),
            locale: Locale(identifier: AppLocale.identifier),
            money: { creditFormat.money($0, currency: $1) })
        VStack(alignment: .leading, spacing: 9) {
            if display.action != .none {
                HStack(spacing: UsageColumn.gap) {
                    usageLabel(L("Org credits"))
                    // An empty track, so a card waiting on sign-in lines up with one that has read.
                    meter(BrimPanelModel.cell(nil), height: 4).frame(maxWidth: .infinity)
                    Button(display.action == .connect ? L("Connect") : L("Reconnect")) {
                        ConsoleSignInWindowController.shared.show(accountID: row.id)
                    }
                    .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(theme.text2).underline()
                    .lineLimit(1)
                    .frame(width: UsageColumn.credit, alignment: .trailing)
                }
            }
            if let balance = display.balance {
                // The bar is what is left of this month's tier limit; the spend itself is in the tooltip.
                creditGrid(label: L("Org credits"), value: balance) {
                    meter(BrimPanelModel.cell(display.remainingPercent, format: creditFormat), height: 4)
                }
                .opacity(display.stale ? 0.48 : 1)
                .help(display.help ?? "")
            }
            if display.mismatch {
                Text(L("Different Console account"))
                    .font(.system(size: 11)).foregroundStyle(theme.warn)
                    .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder private func refreshFailure(_ row: BrimPanelModel.Row) -> some View {
        if row.needsSignIn {
            // The provider refused the login: the numbers cannot come back on their own, so the
            // card says so and offers the same sign-in Settings does (RenewLoginStore).
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "exclamationmark.circle").font(.system(size: 11)).foregroundStyle(theme.warn)
                Text(L("Sign-in needed")).font(.system(size: 11)).foregroundStyle(theme.warn)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let signIn = actions.signIn {
                    Button(row.signingIn ? L("Signing in…") : L("Sign in again")) { signIn(row.id) }
                        .controlSize(.small)
                        .disabled(row.signingIn)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .help(row.refreshProblem?.isEmpty == false ? row.refreshProblem! : L("Sign-in needed"))
        } else if row.refreshFailed {
            // A server-stated 429 hold leads with the wait, so a stale card is not mistaken for a
            // broken account and neither a refresh nor a fresh sign-in is tried inside the window.
            let held = row.serverHoldUntil != nil
            let base = held ? row.refreshFailureTitle
                : row.refreshReading.map { String(format: L("Could not refresh · %@ data"), $0) } ?? L("Could not refresh")
            let retry = held ? row.refreshReading.map { String(format: L("%@ data"), $0) } : nil
            // The reason's first paragraph is on the card: hidden in a tooltip, "Could not refresh"
            // alone left the user guessing what to do. The full text stays in the tooltip.
            let reason = row.refreshProblem?.components(separatedBy: "\n\n").first?.nilIfEmpty
            VStack(alignment: .leading, spacing: 2) {
                Text([base, retry].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 11)).foregroundStyle(theme.text2)
                    .lineLimit(1)
                // A provider-side incident leads: it answers "my side or theirs" before the
                // CLI's own sentence does.
                if let incident = row.providerIncident {
                    Text(String(format: L("Status page: %@"), incident))
                        .font(.system(size: 11)).foregroundStyle(theme.warn)
                        .lineLimit(1)
                } else if let reason {
                    Text(reason).font(.system(size: 11)).foregroundStyle(theme.text2)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .help(failureHelp(row))
        }
    }

    /// The tooltip of a failed read: the status page's incident, then the CLI's full reason.
    private func failureHelp(_ row: BrimPanelModel.Row) -> String {
        let problem = row.refreshProblem?.isEmpty == false ? row.refreshProblem! : L("Could not refresh")
        guard let incident = row.providerIncident else { return problem }
        return String(format: L("Status page: %@"), incident) + "\n\n" + problem
    }

    /// Under an account: the confirm card when it is open, else what a spend just did, else the
    /// reset line ("↺ 1 reset left · expires in 28d"). In live mode a usable line opens the card;
    /// in mirror mode it is plain words.
    @ViewBuilder private func resetArea(_ row: BrimPanelModel.Row) -> some View {
        if let prompt, prompt.accountID == row.id {
            BrimResetConfirmView(row: row, kind: prompt.kind, theme: theme,
                                 kinds: BrimPanelModel.usableKinds(row),
                                 onChoose: actions.chooseReset,
                                 onCancel: actions.cancelReset, onUse: actions.useReset, used: used)
        } else if let use = row.resetUse {
            resetStatus(use, row: row)
        } else if row.resetUnknown == .loginExpiring || row.resetCredits?.note == .loginExpiring {
            resetLine(L("Session needs renewing"), heldOver: false, active: false)
        } else if row.hasNoResetCredits {
            Text(L("No reset credits")).font(.system(size: 11)).foregroundStyle(theme.text3)
        } else if let credits = row.resetCredits {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(credits.lines.enumerated()), id: \.offset) { _, line in
                    if let open = actions.openReset, line.action != .none {
                        Button { open(row.id, line.kind, line.grantID) } label: {
                            resetLine(words.resetLine(line), heldOver: false, active: true)
                        }.buttonStyle(.plain)
                    } else {
                        resetLine(words.resetLine(line), heldOver: credits.heldOver, active: false)
                    }
                }
            }
        }
    }

    private func resetLine(_ text: String, heldOver: Bool, active: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(systemName: "arrow.counterclockwise").font(.system(size: 10, weight: .medium))
            Text(text).font(.system(size: 11))
                .fixedSize(horizontal: false, vertical: true)
            if active {
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
            }
        }
        .foregroundStyle(active ? theme.accent : theme.text2)
        .opacity(heldOver ? 0.6 : 1)
        .contentShape(Rectangle())
    }

    /// "↺ Used · 5 hours %100", "Checking…" while it is measured again.
    private func resetStatus(_ use: BrimPanelModel.ResetUse, row: BrimPanelModel.Row) -> some View {
        let tint: Color = switch use {
        case .used: theme.accent
        case .failed, .refused: theme.warn
        default: theme.text2
        }
        return HStack(alignment: .firstTextBaseline, spacing: 5) {
            switch use {
            case .working, .checking: ProgressView().controlSize(.mini)
            default: Image(systemName: "arrow.counterclockwise").font(.system(size: 10, weight: .medium))
            }
            Text(words.resetUse(use, row: row, used: used, format: BrimPanelModel.Format(locale: Locale(identifier: AppLocale.identifier)))).font(.system(size: 11))
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(tint)
    }

}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

extension BrimPanelModel.Row {
    /// When a server-stated read hold (an HTTP 429 with its wait, ProbeCadence.UsageReadHold) ends.
    var serverHoldUntil: Date? { ProbeCadence.UsageReadHold.shared.firmUntil(id, now: Date()) }

    /// The failed-refresh headline: the server's wait when there is one ("Rate limited · retrying
    /// at 17:08"), since a fresh sign-in or a manual refresh does not lift it; else "Could not refresh".
    var refreshFailureTitle: String {
        guard let until = serverHoldUntil else { return L("Could not refresh") }
        return String(format: L("Rate limited · retrying at %@"), until.formatted(date: .omitted, time: .shortened))
    }
}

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
    /// How limits are drawn.
    var gauge: BrimGaugeStyle = .notch
    /// Where the user put the cards: account ids, column by column. Empty: the panel arranges them.
    var columns: [[String]] = []
    /// What Customize changes. nil: no such button.
    var customize: BrimPanelCustomize? = nil

    enum Tab: String { case accounts, usage }
    @AppStorage("brimPanelTab") private var tabRaw = Tab.accounts.rawValue
    /// Customize is open: the choices under the header, and the cards can be dragged and hidden.
    @State private var editing = false
    @State private var drag: CardDrag?
    /// Ends with the drag however it ends; a drag the system cancels calls no `onEnded`.
    @GestureState private var dragging = false
    @State private var frames = CardFrames()
    private var tab: Tab { usageContent == nil ? .accounts : Tab(rawValue: tabRaw) ?? .accounts }

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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

    /// A picture has no glass behind it.
    private var theme: BrimTheme { snapshotMode ? .of(scheme) : .glass(scheme) }
    private var words: BrimPanelText { BrimPanelText(localize: L) }
    private var rows: [BrimPanelModel.Row] { model.groups.flatMap(\.rows) }
    /// The height the accounts may take before they scroll.
    private var room: CGFloat { max(160, maxHeight - chromeTop) }
    private var packing: BrimCardPacking {
        let cards = rows.map(BrimCardPacking.Card.init)
        let placed = drag?.columns ?? columns
        guard !placed.isEmpty else { return .best(cards, screenWidth: screenWidth, room: room) }
        return .placed(cards, ids: rows.map(\.id), in: placed, screenWidth: screenWidth, keepsEmpty: drag != nil)
    }
    /// The cards on screen, column by column.
    private func ids(_ packing: BrimCardPacking) -> [[String]] {
        packing.columns.map { $0.map { rows[$0].id } }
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
                if editing, tab == .accounts, let customize {
                    BrimCustomizeBar(customize: customize, theme: theme, columns: columnChoice(packing),
                                     mostColumns: BrimCardPacking.mostColumns(rows.count, screenWidth: screenWidth))
                        .padding(EdgeInsets(top: 1, leading: 16, bottom: 10, trailing: 12))
                }
                banner
            }
            .background(measure { chromeTop = $0 })
            if tab == .usage, let usageContent {
                usageContent(width, max(200, maxHeight - chromeTop - 164))
            } else {
                accountsArea(packing)
            }
        }
        .frame(width: width)
        .fixedSize(horizontal: false, vertical: true)
        .background(snapshotMode ? theme.surface : theme.veil)
        .foregroundStyle(theme.text)
        .font(.system(size: 13))
        .monospacedDigit()
        // The popover keeps this view between openings; it opens on the numbers, not mid-edit.
        .onReceive(NotificationCenter.default.publisher(for: NSPopover.didCloseNotification)) { _ in
            editing = false
            drag = nil
        }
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
                        ink: theme.text, dimmed: model.glyph.dashed)
            // The name and the tab words never wrap: on the one-column panel a squeezed header
            // broke them a letter per line. What gives way is the name beside its own mark, and
            // the update time below.
            ViewThatFits(in: .horizontal) {
                headerWords(name: true)
                headerWords(name: false)
            }
            if !snapshotMode {
                HStack(spacing: 2) { headerButtons }.padding(.horizontal, 3).brimGlassBar(theme)
            }
        }
        .frame(height: 26)
        .padding(EdgeInsets(top: 8, leading: 16, bottom: 6, trailing: snapshotMode ? 16 : 8))
    }

    private func headerWords(name: Bool) -> some View {
        HStack(spacing: 6) {
            if name {
                Text(verbatim: "UsageBar").font(.system(size: 13, weight: .semibold)).padding(.leading, 2)
                    .lineLimit(1).fixedSize()
            }
            if usageContent != nil {
                tabSwitch.padding(.leading, name ? 4 : 0).fixedSize()
            } else {
                Text(L(used ? "Used" : "Remaining")).font(.system(size: 11)).foregroundStyle(theme.text2)
                    .lineLimit(1).fixedSize()
            }
            Spacer(minLength: 4)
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
        }
    }

    @ViewBuilder private var headerButtons: some View {
            if tab == .accounts, customize != nil, model.body == .accounts {
                iconButton("slider.horizontal.3", label: L("Customize"), on: editing) { editing.toggle() }
            }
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
                        .padding(.horizontal, 8).frame(height: 20)
                        .background(tab == item.0 ? theme.text.opacity(0.14) : .clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .brimGlassBar(theme)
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

    private func iconButton(_ symbol: String, label: String, on: Bool = false, size: CGFloat = 26,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size / 2, weight: .regular))
                .foregroundStyle(on ? theme.text : theme.text2)
                .frame(width: size, height: size)
                .background(on ? theme.text.opacity(0.10) : .clear, in: Circle())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(on ? .isSelected : [])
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
                ForEach(rows) { row in seat(row, packing) }
            }
            .coordinateSpace(.named(CardFrames.space))
            .overlay(alignment: .topLeading) { floatingCard }
            .padding(EdgeInsets(top: 0, leading: BrimCardPacking.edge, bottom: BrimCardPacking.edge,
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
                    .buttonBorderShape(.capsule)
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
            if index > 0 { Spacer(minLength: BrimCardPacking.rowGap) }
            switch line {
            case .title(let name):
                Text(verbatim: name)
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(theme.text2)
                    .lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: .infinity, minHeight: BrimCardPacking.small, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
            case .window(let window, let cell, let reset, let spend):
                windowRow(window, cell, reset, spend: spend, fresh: !model.dimmed && !row.heldOver)
            }
        }
    }

    private func percent(_ cell: BrimPanelModel.Cell) -> String {
        cell.displayed(used: used, format: BrimPanelModel.Format(locale: Locale(identifier: AppLocale.identifier))).percentText
    }

    // MARK: Cards

    /// One flat stack with a flexible gap between every two lines. When the card is stretched to its
    /// column's end (BrimCardColumns), the room goes first under the name and to the card's end, whose
    /// spacers start from nothing, and only then between the rows. Shared by the rows alone, it left a
    /// card of three rows far looser than the fuller cards beside it.
    private func card(_ row: BrimPanelModel.Row) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            cardHead(row)
            Spacer(minLength: 9)
            Spacer(minLength: 0)
            limits(row)
            extras(row)
            Spacer(minLength: 0)
        }
        .padding(EdgeInsets(top: BrimCardPacking.cardPadding, leading: 12, bottom: BrimCardPacking.cardPadding, trailing: 12))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .brimCard(theme)
        .opacity(dimmed(row))
        .help(row.name)
    }

    /// Under the limits: money, a failed read, resets. Each part brings its own gap, so a part
    /// with nothing to say leaves none behind.
    @ViewBuilder private func extras(_ row: BrimPanelModel.Row) -> some View {
        let money = money(row)
        if !money.isEmpty {
            Spacer(minLength: 8)
            BrimFlow { ForEach(Array(money.enumerated()), id: \.offset) { _, item in moneyItem(item) } }
        }
        if row.provider == "claude", console(row).mismatch {
            Spacer(minLength: 5)
            Text(L("Different Console account"))
                .font(.system(size: 11)).foregroundStyle(theme.warn)
                .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
        }
        if row.provider == "gemini", FlowCreditsStore.shared.isDifferentAccount {
            Spacer(minLength: 5)
            Text(L("Different Google account in Flow"))
                .font(.system(size: 11)).foregroundStyle(theme.warn)
                .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
        }
        if row.needsSignIn || row.refreshFailed {
            Spacer(minLength: 8)
            refreshFailure(row)
        }
        if hasResetArea(row) {
            Spacer(minLength: 8)
            resetArea(row)
        }
    }

    /// Whether `resetArea` draws anything for this account.
    private func hasResetArea(_ row: BrimPanelModel.Row) -> Bool {
        prompt?.accountID == row.id || row.resetUse != nil || row.resetUnknown == .loginExpiring
            || row.resetCredits?.note == .loginExpiring
            || row.resetCredits?.lines.isEmpty == false
    }

    /// Label bold, then the plan and (for duplicate labels) the home folder, wrapping as one text.
    private func nameText(_ row: BrimPanelModel.Row) -> Text {
        let facts = [row.plan, row.home].compactMap { $0 }.joined(separator: " · ")
        let name = Text(verbatim: row.label).font(.system(size: 13, weight: .semibold))
        guard !facts.isEmpty else { return name }
        return name + Text(verbatim: "  " + facts).font(.system(size: 11)).foregroundColor(theme.text2)
    }

    // MARK: Placing the cards

    /// A card on its way to another place: what the panel looks like if it is let go now, and the
    /// copy under the pointer.
    private struct CardDrag {
        var id: String
        /// The columns when the card was picked up. The panel itself shows `columns` during the drag.
        let start: [[String]]
        var columns: [[String]]
        var pointer: CGPoint
        /// From the card's corner to where it was grabbed.
        var grip: CGSize
        var size: CGSize
    }

    /// Where the cards stand, as the last layout had them. A plain object: writing to it while the
    /// cards move must not draw the panel again.
    private final class CardFrames {
        static let space = "cards"
        var of: [String: CGRect] = [:]
    }

    @ViewBuilder private func seat(_ row: BrimPanelModel.Row, _ packing: BrimCardPacking) -> some View {
        if editing, let customize {
            card(row)
                .opacity(drag?.id == row.id ? 0.3 : 1)
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(CardFrames.space)) } action: { frames.of[row.id] = $0 }
                .gesture(moving(row.id, ids(packing), customize), including: rows.count > 1 ? .all : .subviews)
                .onChange(of: dragging) { _, now in
                    guard !now else { return }
                    // After `onEnded`, which comes in the same turn when there is one.
                    Task { @MainActor in if !dragging { drag = nil } }
                }
                .accessibilityActions {
                    ForEach(steps(row.id, ids(packing)), id: \.name) { step in
                        Button(step.name) { customize.arrange(step.columns) }
                    }
                }
        } else {
            card(row)
        }
    }

    private func steps(_ id: String, _ columns: [[String]]) -> [(name: String, columns: [[String]])] {
        [(BrimCardPacking.Step.up, L("Move up")), (.down, L("Move down")), (.left, L("Move left")), (.right, L("Move right"))]
            .compactMap { step, name in BrimCardPacking.stepping(id, step, in: columns).map { (name, $0) } }
    }

    private func moving(_ id: String, _ shown: [[String]], _ customize: BrimPanelCustomize) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(CardFrames.space))
            .updating($dragging) { _, state, _ in state = true }
            .onChanged { value in
                var next = drag
                if next?.id != id {
                    guard let frame = frames.of[id] else { return }
                    next = CardDrag(id: id, start: shown, columns: shown, pointer: value.location,
                                    grip: CGSize(width: value.startLocation.x - frame.minX, height: value.startLocation.y - frame.minY),
                                    size: frame.size)
                }
                guard var next else { return }
                next.pointer = value.location
                let columns = BrimCardPacking.dropping(id, at: value.location, in: next.columns, middles: frames.of.mapValues(\.midY))
                if columns == next.columns {
                    drag = next
                } else {
                    next.columns = columns
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { drag = next }
                }
            }
            .onEnded { _ in
                guard let drag, drag.id == id else { return }
                // Let go where it was: the panel goes on arranging the cards itself.
                if drag.columns != drag.start { customize.arrange(drag.columns.filter { !$0.isEmpty }) }
                self.drag = nil
            }
    }

    @ViewBuilder private var floatingCard: some View {
        if let drag, let row = rows.first(where: { $0.id == drag.id }) {
            card(row)
                .frame(width: drag.size.width, height: drag.size.height)
                .background(theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
                .offset(x: drag.pointer.x - drag.grip.width, y: drag.pointer.y - drag.grip.height)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    /// 0: the panel arranges the cards. A number arranges them in that many columns to start from.
    private func columnChoice(_ packing: BrimCardPacking) -> Binding<Int> {
        Binding(get: { columns.isEmpty ? 0 : packing.columns.count }, set: { count in
            guard count > 0 else { customize?.arrange([]); return }
            customize?.arrange(ids(.pack(rows.map(BrimCardPacking.Card.init), columns: count)))
        })
    }

    /// The account's name; while Customize is open, with a handle and the button that hides the card.
    @ViewBuilder private func cardHead(_ row: BrimPanelModel.Row) -> some View {
        if editing, let customize {
            HStack(spacing: 4) {
                headLine(row)
                if rows.count > 1 {
                    Image(systemName: "line.3.horizontal").font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(theme.text2)
                        .frame(width: 20, height: 20)
                        .help(L("Drag to move"))
                        .accessibilityHidden(true)
                }
                cardButton("minus", label: L("Hide from the panel"), enabled: customize.canHide) { customize.hide(row.id) }
            }
            // The buttons stand taller than the name; the card keeps its height while editing.
            .frame(height: 16)
        } else {
            headLine(row)
        }
    }

    private func cardButton(_ symbol: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 9, weight: .semibold))
                .foregroundStyle(theme.text2)
                .frame(width: 20, height: 20)
                .background(theme.text.opacity(0.09), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .help(label)
        .accessibilityLabel(label)
    }

    private func headLine(_ row: BrimPanelModel.Row) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            BrimProviderMark(provider: row.provider, size: 12)
            nameText(row)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The limit's line. The notch compares what is left with the time left, so it is coloured only
    /// for a reading that is current.
    private func meter(_ window: BrimPanelModel.Window, _ cell: BrimPanelModel.Cell,
                       _ reset: BrimPanelModel.ResetTime?, fresh: Bool) -> some View {
        var line = BrimGauge(remaining: cell.remaining, timeLeft: reset?.minutes.map { TimeInterval($0 * 60) },
                             length: window.length, used: used)
        line.behind = line.behind && fresh
        return BrimGaugeView(gauge: line, style: gauge, parts: window.parts, track: theme.mutedFill,
                             fill: theme.barFill(cell.level), ink: theme.text, accent: theme.accent)
            .opacity(cell.remaining == nil ? 0.5 : 1)
    }

    private func windowHelp(_ window: BrimPanelModel.Window, _ reset: BrimPanelModel.ResetTime?) -> String {
        guard let reset else { return words.window(window) }
        return words.window(window) + " · " + String(format: L("resets %@"), reset.clock)
            + (gauge == .notch && reset.minutes != nil ? "\n" + L("The notch marks the time left. It is colored when the limit is going faster.") : "")
    }

    private func spend(_ row: BrimPanelModel.Row, _ window: BrimPanelModel.Window) -> BrimPanelModel.WindowSpend? {
        let key: String
        switch window {
        case .fiveHour: key = "five_hour"
        case .weekly: key = "seven_day"
        case .model: key = "seven_day_fable"
        case .credits: return nil
        }
        return row.windowSpend[key]
    }

    private var creditFormat: BrimPanelModel.Format {
        BrimPanelModel.Format(locale: Locale(identifier: AppLocale.identifier))
    }

    /// Fixed widths keep every account's lines aligned.
    private enum UsageColumn {
        /// Fits "Haftalık" and "5 hours"; a longer model name is cut and stands whole in the tooltip.
        static let label: CGFloat = 58
        /// Fits "%100".
        static let percent: CGFloat = 38
        /// Fits "23 sa 59 dk".
        static let countdown: CGFloat = 64
        static let gap: CGFloat = 6
    }

    private func windowRow(_ window: BrimPanelModel.Window, _ cell: BrimPanelModel.Cell,
                           _ reset: BrimPanelModel.ResetTime?, spend: BrimPanelModel.WindowSpend? = nil,
                           fresh: Bool) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            HStack(spacing: UsageColumn.gap) {
                Text(words.window(window)).font(.system(size: 12)).foregroundStyle(theme.text2)
                    .lineLimit(1)
                    .frame(width: UsageColumn.label, alignment: .leading)
                meter(window, cell, reset, fresh: fresh).frame(maxWidth: .infinity)
                Text(percent(cell))
                    .font(.system(size: 12, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(cell.remaining == nil ? theme.text3 : theme.ink(cell.level))
                    .lineLimit(1)
                    .frame(width: UsageColumn.percent, alignment: .trailing)
                Text(reset.map(words.resetShort) ?? "")
                    .font(.system(size: 11)).monospacedDigit().foregroundStyle(theme.text2)
                    .lineLimit(1).minimumScaleFactor(0.85)
                    .frame(width: UsageColumn.countdown, alignment: .trailing)
            }
            .frame(height: BrimCardPacking.line)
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

    // MARK: Money

    /// One credit on the line under the limits: what it is, how much there is, and what follows
    /// ("11 Dec", "Off"), or the button that connects it.
    private struct Money {
        var label: String
        var amount: String
        var detail = ""
        var warning = false
        var faded = false
        var help = ""
        var action: (title: String, run: () -> Void)? = nil
        var disconnect: (() -> Void)? = nil
    }

    private func console(_ row: BrimPanelModel.Row) -> ConsoleAccounts.Display {
        let store = ConsoleCreditsStore.shared
        return ConsoleAccounts.display(
            state: store.state(for: row.id), mismatch: store.isDifferentAccount(row.id),
            locale: Locale(identifier: AppLocale.identifier),
            money: { creditFormat.money($0, currency: $1) })
    }

    /// The account's credits in reading order. Claude: the Console organization's prepaid balance,
    /// or the link that opens that account's own Console sign-in, then Extra usage and promotions.
    /// Gemini shows its balance when the CLI reports it.
    private func money(_ row: BrimPanelModel.Row) -> [Money] {
        var items: [Money] = []
        if row.provider == "claude" {
            let display = console(row)
            var item = Money(label: L("Org credits"), amount: "")
            if let balance = display.balance {
                item = Self.split(label: item.label, value: balance)
                item.faded = display.stale
                item.help = display.help ?? ""
            }
            if display.action != .none {
                item.action = (display.action == .connect ? L("Connect") : L("Reconnect"),
                               { ConsoleSignInWindowController.shared.show(accountID: row.id) })
            }
            if display.balance != nil || item.action != nil { items.append(item) }
        }
        if row.creditsOnly {
            items += allowance(row)
        } else if row.provider != "gemini" || row.credit != nil {
            let label = row.provider == "gemini" ? L("AI credits") : row.provider == "claude" ? L("Extra usage") : L("Credit")
            // The label names the unit, so a credit balance is its number alone, like the Colab units.
            let balance = row.credit?.codex.flatMap { $0.unlimited ? nil : $0.balance }.map(creditFormat.number)
            var item = Self.split(label: label, value: balance
                ?? row.credit?.tableText(used: used, format: creditFormat, localize: L) ?? "–")
            item.warning = row.credit?.spendLimitReached == true
            if row.provider == "gemini" {
                item.help = L("Google AI credits: pay for more Gemini, Flow and Antigravity use after your plan’s limit. They are not API credits.")
            }
            item.faded = row.creditHeldOver && !row.heldOver && item.amount != "–"
            items.append(item)
        }
        if row.provider == "gemini" { items.append(flow(row)) }
        for promo in row.promotions {
            var item = Money(label: L("Promotion"), amount: promo.text(format: creditFormat, localize: L))
            item.detail = promo.expiresIn ?? ""
            item.help = promo.expiresIn.map { String(format: L("expires in %@"), $0) } ?? ""
            items.append(item)
        }
        if let units = row.colabUnits {
            items.append(Money(label: "Colab", amount: creditFormat.number(units), help: L("Colab compute units")))
        }
        return items
    }

    /// ElevenLabs: how many credits are left (or used, as the percentages are shown) of the period's.
    /// Beside it the voices kept, and what going past the allowance has cost, once it has.
    private func allowance(_ row: BrimPanelModel.Row) -> [Money] {
        var item = Money(label: used ? L("Used") : L("Remaining"), amount: "–")
        if let left = row.credit?.codex?.balance, let total = row.creditPeriod?.allowance {
            item.amount = creditFormat.number(used ? total - left : max(0, left))
            item.detail = "/ " + creditFormat.number(total)
        }
        var items = [item]
        if let voices = row.creditPeriod?.voices, let limit = row.creditPeriod?.voiceLimit {
            items.append(Money(label: L("Voices"), amount: creditFormat.number(Double(voices)),
                               detail: "/ " + creditFormat.number(Double(limit)), help: L("Custom voice slots in use")))
        }
        if let overage = row.creditPeriod?.overage, let currency = row.creditPeriod?.currency {
            items.append(Money(label: L("Extra usage"), amount: creditFormat.money(overage, currency: currency)))
        }
        return items
    }

    /// Google Flow's credits, or the link that opens its sign-in.
    private func flow(_ row: BrimPanelModel.Row) -> Money {
        let store = FlowCreditsStore.shared
        // The product's bare name, so all three Google balances stay on one line of the card.
        var item = Money(label: "Flow", amount: "", help: L("Flow credits"))
        let connect = { _ = Task { await store.signIn { ConsoleSignInWindowController.flow.show(accountID: row.id) } } }
        switch store.shownState {
        case .notConnected: item.action = (L("Connect"), connect)
        case .needsReconnect: item.action = (L("Reconnect"), connect)
        case .unavailable: item.amount = "–"
        case .ready(let reading, _, let stale):
            item.amount = creditFormat.number(Double(reading.credits))
            item.faded = stale
            if let renewsAt = reading.renewsAt, let left = creditFormat.duration(until: renewsAt, now: .now) {
                item.detail = left
                item.help += "\n" + String(format: L("Renews on %@"), creditFormat.reading(renewsAt, now: .now))
            }
        }
        if store.state != .notConnected, !DemoUsage.isActive { item.disconnect = { Task { await store.disconnect() } } }
        return item
    }

    /// Every credit text joins its amount to the rest with its first " · ".
    private static func split(label: String, value: String) -> Money {
        let parts = value.components(separatedBy: " · ")
        return Money(label: label, amount: parts.first ?? value, detail: parts.dropFirst().joined(separator: " · "))
    }

    private func moneyItem(_ item: Money) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(item.label).foregroundStyle(theme.text2)
            if !item.amount.isEmpty {
                Text(item.amount).fontWeight(.semibold)
                    .foregroundStyle(item.warning ? theme.warn : item.amount == "–" ? theme.text3 : theme.text)
            }
            if !item.detail.isEmpty {
                Text(item.detail).foregroundStyle(item.warning ? theme.warn : theme.text2).truncationMode(.tail)
            }
            if let action = item.action {
                Button(action: action.run) { Text(action.title).underline().foregroundStyle(theme.text) }
                    .buttonStyle(.plain)
            }
        }
        .font(.system(size: 11)).monospacedDigit().lineLimit(1)
        .frame(minHeight: BrimCardPacking.small)
        .opacity(item.faded ? 0.48 : 1)
        .help(item.help)
        .accessibilityElement(children: item.action == nil ? .combine : .contain)
        .contextMenu {
            if let disconnect = item.disconnect { Button(L("Disconnect"), action: disconnect) }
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
                        .buttonBorderShape(.capsule)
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
        } else if let credits = row.resetCredits {
            VStack(alignment: .leading, spacing: 5) {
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

    /// The accent is on the arrows alone: three resets in a row, all of them blue, drew the eye
    /// before the limits did.
    private func resetLine(_ text: String, heldOver: Bool, active: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(systemName: "arrow.counterclockwise").font(.system(size: 10, weight: .medium))
                .foregroundStyle(active ? theme.accent : theme.text2)
            Text(text).font(.system(size: 11)).foregroundStyle(active ? theme.text : theme.text2)
                .fixedSize(horizontal: false, vertical: true)
            if active {
                Image(systemName: "chevron.right").font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(theme.accent)
            }
        }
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

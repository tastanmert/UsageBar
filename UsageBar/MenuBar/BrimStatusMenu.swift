import AppKit

/// UsageBar's status item: the ticks of the mark with the displayed windows' remaining quota, and the
/// menu on right-, control- or option-click. The mark comes from `BrimPanelModel`, the same reading
/// the panel shows.
extension StatusItemController {
    /// Draws the mark and its figure. Returns without touching the button when nothing changed.
    func applyBrimFace(to button: NSStatusBarButton) {
        let model = BrimPanelHost.model()
        let prefs = BrimSettingsPrefs.shared
        let rows = model.groups.flatMap(\.rows)
        if model.body == .accounts || model.body == .noAccounts {
            let pruned = prefs.menuSelection.pruned(rows: rows)
            if pruned != prefs.menuSelection { prefs.menuSelection = pruned }
        }
        let segments = prefs.menuBarText == .selected
            ? prefs.menuSelection.segments(rows: rows, used: prefs.displayMode == .used, format: BrimPanelHost.format) : []
        let tooltip = Self.brimTooltip(model) + (segments.isEmpty ? "" : "\n" + segments.map { segment in
            (rows.first { $0.id == segment.id }?.name ?? segment.id) + ": "
                + segment.parts.map { $0.window.tag + " " + $0.value }.joined(separator: " · ")
        }.joined(separator: "\n"))
        let glyph = BrimSettingsPrefs.menuBarGlyph(for: model)
        let style = BrimMenuStrip.Style(showWindowTags: prefs.menuSelection.showWindowTags,
                                        monochrome: BrimMenuStrip.currentMonochrome)
        let marks = prefs.menuBarText == .selected && segments.isEmpty
            ? BrimMenuBarText.accountMarks(model.hiding(SettingsStore.shared.panelHiddenAccounts)) : []
        let face = BrimFace(glyph: glyph, marks: marks, tooltip: tooltip, segments: segments, style: style)
        if !BrimMenuBarText.showsCup(prefs.menuBarText, segments: segments) {
            guard face != Self.lastBrimFace else { return }
            Self.lastBrimFace = face
            button.image = Self.fittedStrip(segments, style: style)
            button.attributedTitle = NSAttributedString()
            button.imagePosition = .imageOnly
            button.toolTip = tooltip
            button.setAccessibilityLabel(tooltip)
            watchStripFit(button)
            return
        }
        guard face != Self.lastBrimFace else { return }
        Self.lastBrimFace = face
        Self.strip = nil
        button.image = BrimCup.templateImage(marks.isEmpty ? [glyph] : marks)
        if let text = glyph.text {
            button.attributedTitle = NSAttributedString(string: " " + text, attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular),
            ])
            button.imagePosition = .imageLeading
        } else {
            button.attributedTitle = NSAttributedString()
            button.imagePosition = .imageOnly
        }
        button.toolTip = tooltip
        button.setAccessibilityLabel(tooltip)
    }

    private struct BrimFace: Equatable {
        var glyph: BrimPanelModel.Glyph
        /// One per account, in place of `glyph`; empty otherwise.
        var marks: [BrimPanelModel.Glyph]
        var tooltip: String
        var segments: [BrimMenuSelection.Segment]
        var style: BrimMenuStrip.Style
    }

    private static var lastBrimFace: BrimFace?
    /// The next `applyBrimFace` draws even when nothing changed.
    static func forgetBrimFace() { lastBrimFace = nil }

    private static func brimTooltip(_ model: BrimPanelModel) -> String {
        var lines = ["UsageBar", L(BrimSettingsPrefs.shared.displayMode == .used ? "Used" : "Remaining")]
        switch model.banner {
        case .unavailable: lines.append(L("Usage data unavailable."))
        case .stale(let minutes): lines.append(BrimPanelText(localize: L).stale(minutes))
        case .offline(let last): lines.append(BrimPanelText(localize: L).offline(last))
        case nil: break
        }
        if let tightest = model.tightest { lines.append(tightestText(tightest)) }
        return lines.joined(separator: "\n")
    }

    /// "Tightest: Work 9% · 18:46", "Limit" at a wall.
    private static func tightestText(_ t: BrimPanelModel.Tightest) -> String {
        L("Tightest:") + " " + t.accountName + " " +
            BrimPanelModel.cell(t.remaining).displayed(used: BrimSettingsPrefs.shared.displayMode == .used,
                                                      format: BrimPanelHost.format).percentText
    }

    // MARK: - Menu

    /// Right-click is for commands only: every number, reset and account is one click away in the
    /// panel, and a second, worse copy of it here was what made the menu long.
    func showBrimMenu(from button: NSStatusBarButton) {
        makeBrimMenu(shortcut: AlertPrefs.shared.hotKeyRefusal == nil ? AlertPrefs.shared.hotKey : nil,
                     update: UpdateAvailability.shared.busy == nil ? UpdateAvailability.shared.version : nil)
            .popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
    }

    /// - Parameters:
    ///   - shortcut: the global shortcut in force, shown beside the item it stands for.
    ///   - update: the version waiting to be installed, if any.
    func makeBrimMenu(shortcut: KeyShortcut?, update: String?) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let open = item(L("Open UsageBar"), #selector(brimOpenPanel), key: "")
        if let shortcut, let key = shortcut.menuKey {
            open.keyEquivalent = key
            open.keyEquivalentModifierMask = shortcut.modifiers.flags
        }
        menu.addItem(open)
        menu.addItem(item(L("Refresh now"), #selector(brimRefresh), key: "r"))
        menu.addItem(.separator())
        if let update {
            menu.addItem(item(String(format: L("Update to %@"), update), #selector(brimInstallUpdate), key: ""))
        }
        menu.addItem(item(L("Settings…"), #selector(brimOpenSettings), key: ","))
        menu.addItem(.separator())
        let quit = item(L("Quit UsageBar"), #selector(NSApplication.terminate(_:)), key: "q")
        quit.target = NSApp
        menu.addItem(quit)
        return menu
    }

    private func item(_ title: String, _ action: Selector, key: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        item.keyEquivalentModifierMask = [.command]
        item.allowsAutomaticKeyEquivalentLocalization = false
        return item
    }

    @objc private func brimRefresh() { BrimPanelHost.refreshNow() }
    @objc private func brimOpenSettings() { StatusItemController.openSettingsWindow() }
    @objc private func brimInstallUpdate() { UpdaterController.shared.installNow() }

    @objc private func brimOpenPanel() {
        guard let button = statusItem?.button else { return }
        DispatchQueue.main.async { button.performClick(nil) }
    }
}

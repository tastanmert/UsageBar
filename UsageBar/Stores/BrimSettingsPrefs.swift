import AppKit
import Observation

/// UsageBar's own preferences from the settings window. Stored in UsageBar's defaults domain
/// (`app.usagebar.*`), never in UsageBar's, an account folder or a provider file.
@MainActor
@Observable
final class BrimSettingsPrefs {
    static let shared = BrimSettingsPrefs()

    var menuSelection: BrimMenuSelection {
        didSet {
            guard menuSelection != oldValue else { return }
            UserDefaults.standard.set(menuSelection.windows, forKey: "brimMenuWindows")
            UserDefaults.standard.set(menuSelection.showLabels, forKey: "brimMenuLabels")
            UserDefaults.standard.set(menuSelection.showWindowTags, forKey: "brimMenuWindowTags")
            UsageStore.shared.onChange?()
        }
    }

    var displayMode: DisplayMode {
        didSet {
            UserDefaults.standard.set(displayMode.rawValue, forKey: "brimDisplayMode")
            // The status line and the widget read the choice from the snapshot, which is written
            // from this one; it also repaints the menu bar.
            SettingsStore.shared.displayMode = displayMode
        }
    }

    var menuBarText: BrimMenuBarText {
        didSet {
            UserDefaults.standard.set(menuBarText.rawValue, forKey: BrimMenuBarText.defaultsKey)
            // The status item is AppKit and repaints on the store's change hook.
            UsageStore.shared.onChange?()
        }
    }

    var appearance: BrimAppearance {
        didSet {
            UserDefaults.standard.set(appearance.rawValue, forKey: BrimAppearance.defaultsKey)
            applyAppearance()
        }
    }

    private init() {
        let defaults = UserDefaults.standard
        menuSelection = BrimMenuSelection(
            windows: defaults.dictionary(forKey: "brimMenuWindows") as? [String: [String]] ?? [:],
            showLabels: defaults.bool(forKey: "brimMenuLabels"),
            showWindowTags: defaults.object(forKey: "brimMenuWindowTags") as? Bool ?? true)
        displayMode = DisplayMode(rawValue: defaults.string(forKey: "brimDisplayMode") ?? "") ?? .remaining
        let savedMenuText = BrimMenuBarText(rawValue: defaults.string(forKey: BrimMenuBarText.defaultsKey) ?? "")
            ?? BrimMenuBarText.fallback
        menuBarText = savedMenuText == .countdown ? .percent : savedMenuText
        // Choices of a panel that no longer has them: the layout works itself out from the accounts.
        for key in ["brimPanelArrangement", "brimPanelColumns", "brimPanelGroupByProvider", "brimPanelDensity",
                    "panelColumns", "panelDensity", "groupByProvider"] { defaults.removeObject(forKey: key) }
        appearance = BrimAppearance(rawValue: defaults.string(forKey: BrimAppearance.defaultsKey) ?? "")
            ?? .system
    }

    /// Sets this process's appearance; nil follows the system.
    func applyAppearance() {
        switch appearance {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    static func menuBarGlyph(for model: BrimPanelModel) -> BrimPanelModel.Glyph {
        BrimMenuBarText.face(shared.menuBarText, model: model, selection: shared.menuSelection,
                             used: shared.displayMode == .used, format: BrimPanelHost.format)
    }
}

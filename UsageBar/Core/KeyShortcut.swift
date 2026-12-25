import Foundation

/// One keyboard combination: a physical key and the modifiers held with it. Pure, so the rules for
/// what may be a system-wide shortcut and how a choice is stored are tested without a keyboard;
/// GlobalHotKey registers it and BrimShortcutField records it.
struct KeyShortcut: Equatable, Sendable {
    struct Modifiers: OptionSet, Sendable {
        let rawValue: Int
        static let control = Modifiers(rawValue: 1)
        static let option = Modifiers(rawValue: 2)
        static let shift = Modifiers(rawValue: 4)
        static let command = Modifiers(rawValue: 8)

        /// In the order macOS writes them.
        var symbols: String {
            (contains(.control) ? "⌃" : "") + (contains(.option) ? "⌥" : "")
                + (contains(.shift) ? "⇧" : "") + (contains(.command) ? "⌘" : "")
        }
    }

    /// The virtual key code (`kVK_…`): the key's place on the keyboard, whatever the layout prints on it.
    var keyCode: Int
    var modifiers: Modifiers

    /// Why a combination cannot be the shortcut.
    enum Refusal: Equatable {
        /// Typing would trigger it: no ⌘, ⌃ or ⌥ held, and not a function key.
        case needsModifier
        /// macOS itself answers to it (Spotlight, Mission Control, screenshots).
        case system
        /// Registering failed.
        case taken
    }

    var refusal: Refusal? {
        if Self.functionKeys[keyCode] != nil { return nil }
        return modifiers.isDisjoint(with: [.command, .control, .option]) ? .needsModifier : nil
    }

    /// Whether other apps are likely to miss it: ⌘ and one key is how they spell their own commands
    /// (⌘C), and ⌥ and one key types a character (@ on some keyboards). Allowed, and said in Settings.
    var takesFromApps: Bool {
        modifiers == .command || modifiers.subtracting(.shift) == .option
    }

    // MARK: - Storage

    /// "32+10": the key code and the modifiers.
    var stored: String { "\(keyCode)+\(modifiers.rawValue)" }

    init(keyCode: Int, modifiers: Modifiers) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// Reads a stored choice; the names are the three fixed combinations offered up to 0.88.14.
    init?(stored: String) {
        switch stored {
        case "optionCommandU": self.init(keyCode: 32, modifiers: [.option, .command])
        case "controlOptionU": self.init(keyCode: 32, modifiers: [.control, .option])
        case "controlOptionCommandU": self.init(keyCode: 32, modifiers: [.control, .option, .command])
        default:
            let parts = stored.split(separator: "+").compactMap { Int($0) }
            guard parts.count == 2, (0...127).contains(parts[0]), (0...15).contains(parts[1]) else { return nil }
            self.init(keyCode: parts[0], modifiers: Modifiers(rawValue: parts[1]))
            guard refusal == nil else { return nil }
        }
    }

    // MARK: - Names

    static let functionKeys: [Int: String] = [
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9",
        109: "F10", 103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17",
        79: "F18", 80: "F19", 90: "F20",
    ]

    /// Keys whose character says nothing readable.
    static let namedKeys: [Int: String] = [
        36: "↩", 48: "⇥", 49: "␣", 51: "⌫", 53: "⎋", 76: "⌤", 115: "↖", 116: "⇞", 117: "⌦", 119: "↘",
        121: "⇟", 123: "←", 124: "→", 125: "↓", 126: "↑",
    ]

    /// "⌥⌘U". `character` is what the current layout prints on the key, nil when it says nothing.
    func label(character: String?) -> String {
        modifiers.symbols + (Self.functionKeys[keyCode] ?? Self.namedKeys[keyCode]
            ?? character?.uppercased() ?? "#\(keyCode)")
    }
}

import AppKit
import Carbon.HIToolbox

/// The system-wide shortcut that opens and closes the panel: any combination the user records
/// (Settings > General). Carbon's hot key API: it needs no Accessibility permission, and the key is
/// delivered to UsageBar only, never typed into the frontmost app.
@MainActor
final class GlobalHotKey {
    static let shared = GlobalHotKey()

    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private init() {}

    /// Registers `shortcut` in place of the current one, or none. Returns why it could not be.
    @discardableResult
    func apply(_ shortcut: KeyShortcut?) -> KeyShortcut.Refusal? {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
        guard let shortcut else { return nil }
        if let refusal = shortcut.refusal { return refusal }
        if Self.isSystemShortcut(shortcut) { return .system }
        installHandlerIfNeeded()
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: OSType(0x5542_4152), id: 1)   // "UBAR"
        let status = RegisterEventHotKey(UInt32(shortcut.keyCode), shortcut.modifiers.carbon, id,
                                         GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else { return .taken }
        hotKey = ref
        return nil
    }

    private func installHandlerIfNeeded() {
        guard handler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            Task { @MainActor in StatusItemController.shared?.toggleFromHotKey() }
            return noErr
        }, 1, &spec, nil, &handler)
    }

    /// Whether macOS answers to the combination itself (System Settings > Keyboard Shortcuts, the
    /// switched-on ones). Registering over one succeeds and then never fires.
    private static func isSystemShortcut(_ shortcut: KeyShortcut) -> Bool {
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr,
              let entries = list?.takeRetainedValue() as? [[String: Any]] else { return false }
        return entries.contains { entry in
            entry[kHISymbolicHotKeyEnabled as String] as? Bool == true
                && entry[kHISymbolicHotKeyCode as String] as? Int == shortcut.keyCode
                && (entry[kHISymbolicHotKeyModifiers as String] as? Int).map { UInt32($0) & 0x1F00 }
                    == shortcut.modifiers.carbon
        }
    }
}

extension KeyShortcut.Modifiers {
    var carbon: UInt32 {
        (contains(.control) ? UInt32(controlKey) : 0) | (contains(.option) ? UInt32(optionKey) : 0)
            | (contains(.shift) ? UInt32(shiftKey) : 0) | (contains(.command) ? UInt32(cmdKey) : 0)
    }

    init(_ flags: NSEvent.ModifierFlags) {
        self = []
        if flags.contains(.control) { insert(.control) }
        if flags.contains(.option) { insert(.option) }
        if flags.contains(.shift) { insert(.shift) }
        if flags.contains(.command) { insert(.command) }
    }

    var flags: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if contains(.control) { flags.insert(.control) }
        if contains(.option) { flags.insert(.option) }
        if contains(.shift) { flags.insert(.shift) }
        if contains(.command) { flags.insert(.command) }
        return flags
    }
}

extension KeyShortcut {
    /// "⌥⌘U", with the letter the current keyboard layout prints on the key.
    @MainActor var label: String { label(character: Self.character(for: keyCode)) }

    /// The key as a menu item takes it; nil for one a menu cannot show.
    @MainActor var menuKey: String? {
        if let name = Self.functionKeys[keyCode], let number = Int(name.dropFirst()) {
            return UnicodeScalar(NSF1FunctionKey + number - 1).map(String.init)
        }
        if keyCode == kVK_Space { return " " }
        return Self.namedKeys[keyCode] == nil ? Self.character(for: keyCode)?.lowercased() : nil
    }

    /// What the key types with nothing held, from the layout in use (its ASCII-capable stand-in for
    /// one that types no Latin letters).
    @MainActor static func character(for keyCode: Int) -> String? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
        var dead: UInt32 = 0, length = 0
        var characters = [UniChar](repeating: 0, count: 4)
        let status = data.withUnsafeBytes { raw -> OSStatus in
            guard let layout = raw.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return OSStatus(paramErr) }
            return UCKeyTranslate(layout, UInt16(keyCode), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                                  OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, characters.count, &length, &characters)
        }
        guard status == noErr, length > 0 else { return nil }
        let text = String(utf16CodeUnits: characters, count: length).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
}

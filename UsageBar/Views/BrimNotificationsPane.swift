import AppKit
import SwiftUI

/// Settings > Notifications: the per-account limit alerts and the providers' status pages.
struct BrimNotificationsPane: View {
    @Bindable var prefs = AlertPrefs.shared

    var body: some View {
        BrimSettingsGroup("") {
            BrimSettingsRow(title: L("Limit filling up"),
                            subtitle: L("Once per account and window, and again when it is used up.")) {
                BrimSegmented(options: LimitAlertLogic.thresholdChoices.map { ($0, $0 == 0 ? L("Off") : BrimPercent.text($0, locale: Locale(identifier: AppLocale.identifier))) },
                              selection: $prefs.limitThreshold)
            }
            BrimSettingsDivider()
            BrimSettingsRow(title: L("Unused week"),
                            subtitle: L("A day before a weekly window resets with half or more of it left.")) {
                BrimSwitch(L("Unused week"), isOn: $prefs.unusedWeekly)
            }
            BrimSettingsDivider()
            BrimSettingsRow(title: L("Service incidents"),
                            subtitle: L("From the providers' own status pages.")) {
                BrimSegmented(options: [(AlertPrefs.ServiceAlerts.off, L("Off")), (.panel, L("In the panel")),
                                        (.notify, L("Panel and notification"))],
                              selection: $prefs.serviceAlerts)
            }
        }
    }
}

/// General > App: the shortcut that opens the panel from anywhere, recorded by pressing it.
struct BrimHotKeyRow: View {
    private var prefs: AlertPrefs { .shared }

    var body: some View {
        BrimSettingsRow(title: L("Open panel shortcut"), subtitle: note) {
            BrimShortcutField(shortcut: prefs.hotKey) { prefs.setHotKey($0) }
        }
    }

    /// Why the last press was refused, or what the shortcut in force takes from other apps.
    private var note: String? {
        switch prefs.hotKeyRefusal {
        case nil: prefs.hotKey.flatMap { $0.takesFromApps ? String(format: L("Other apps no longer get %@."), $0.label) : nil }
        case .needsModifier: L("Hold ⌘, ⌃ or ⌥ with the key.")
        case .system: L("macOS uses this shortcut. Choose another.")
        case .taken: L("Another app already uses this shortcut.")
        }
    }
}

/// Click, press the combination, done. Esc leaves the old one, Delete removes it.
struct BrimShortcutField: View {
    let shortcut: KeyShortcut?
    let commit: (KeyShortcut?) -> Void
    @State private var recorder = BrimShortcutRecorder()
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = BrimTheme.glass(scheme)
        HStack(spacing: 6) {
            Button { recorder.recording ? recorder.stop() : recorder.start(commit) } label: {
                Text(verbatim: title)
                    .foregroundStyle(recorder.recording ? theme.accent : theme.text)
                    .frame(minWidth: 96)
            }
            .buttonStyle(BrimSettingsButtonStyle())
            .overlay {
                if recorder.recording { Capsule().stroke(theme.accent) }
            }
            .help(L("Click, then press the keys. Esc cancels, Delete removes."))
            if shortcut != nil, !recorder.recording {
                Button { commit(nil) } label: {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(theme.text2)
                        .frame(width: 18, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("Remove shortcut"))
                .help(L("Remove shortcut"))
            }
        }
        .onDisappear { recorder.stop() }
    }

    private var title: String {
        guard recorder.recording else { return shortcut?.label ?? L("Record shortcut") }
        return recorder.held.isEmpty ? L("Press the keys…") : recorder.held.symbols
    }
}

/// Listens to the Settings window's own key presses while a shortcut is being recorded. The shortcut
/// in force is let go meanwhile, so pressing it again records it rather than opening the panel.
@MainActor
@Observable
final class BrimShortcutRecorder {
    private(set) var recording = false
    /// The modifiers held right now, shown as they are pressed.
    private(set) var held: KeyShortcut.Modifiers = []
    @ObservationIgnored private var monitor: Any?
    @ObservationIgnored private var resign: NSObjectProtocol?

    func start(_ commit: @escaping (KeyShortcut?) -> Void) {
        guard !recording else { return }
        recording = true
        held = []
        GlobalHotKey.shared.apply(nil)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged, .leftMouseUp]) { [weak self] event in
            guard let self, self.recording else { return event }
            switch event.type {
            case .flagsChanged:
                self.held = KeyShortcut.Modifiers(event.modifierFlags)
                return nil
            case .keyDown:
                let pressed = KeyShortcut(keyCode: Int(event.keyCode), modifiers: .init(event.modifierFlags))
                self.stop()
                // Esc and Delete on their own are the field's, not a shortcut.
                if pressed.modifiers.isEmpty, pressed.keyCode == 53 { return nil }
                commit(pressed.modifiers.isEmpty && [51, 117].contains(pressed.keyCode) ? nil : pressed)
                return nil
            default:
                // A click elsewhere ends it. After the event, so the field's own button still finds
                // it recording and stops it rather than starting it again.
                DispatchQueue.main.async { self.stop() }
                return event
            }
        }
        resign = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: nil,
                                                        queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop() }
        }
    }

    func stop() {
        guard recording else { return }
        recording = false
        held = []
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let resign { NotificationCenter.default.removeObserver(resign) }
        (monitor, resign) = (nil, nil)
        AlertPrefs.shared.applyHotKey()
    }
}

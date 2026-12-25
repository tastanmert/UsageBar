import Foundation
import Observation

/// The settings of the Notifications tab, the global shortcut and keeping the Mac awake.
/// UsageBar's own defaults domain only.
@MainActor
@Observable
final class AlertPrefs {
    static let shared = AlertPrefs()

    /// Used percent at which a window's alert fires; 0 is off (LimitAlertLogic.thresholdChoices).
    var limitThreshold: Int {
        didSet { UserDefaults.standard.set(limitThreshold, forKey: Keys.threshold) }
    }

    /// The weekly window resets within a day with half or more of it unused.
    var unusedWeekly: Bool {
        didSet { UserDefaults.standard.set(unusedWeekly, forKey: Keys.unusedWeekly) }
    }

    /// What happens when a provider's status page reports an incident.
    enum ServiceAlerts: Hashable { case off, panel, notify }

    /// One choice over the two stored switches (reading the pages, and notifying).
    var serviceAlerts: ServiceAlerts {
        get { !serviceStatus ? .off : serviceStatusNotify ? .notify : .panel }
        set {
            serviceStatusNotify = newValue == .notify
            serviceStatus = newValue != .off
        }
    }

    /// Read status.claude.com and status.openai.com and show an incident in the panel.
    private(set) var serviceStatus: Bool {
        didSet {
            UserDefaults.standard.set(serviceStatus, forKey: Keys.serviceStatus)
            ServiceStatusStore.shared.settingChanged()
        }
    }

    /// And post a notification when one starts.
    private(set) var serviceStatusNotify: Bool {
        didSet { UserDefaults.standard.set(serviceStatusNotify, forKey: Keys.serviceStatusNotify) }
    }

    /// The shortcut that opens the panel from anywhere; nil has none.
    private(set) var hotKey: KeyShortcut?
    /// Why the last recorded combination, or the saved one at launch, is not in force.
    private(set) var hotKeyRefusal: KeyShortcut.Refusal?

    /// Takes a recorded combination when it can be registered; otherwise the one before it stays.
    func setHotKey(_ shortcut: KeyShortcut?) {
        if let refusal = GlobalHotKey.shared.apply(shortcut) {
            GlobalHotKey.shared.apply(hotKey)
            hotKeyRefusal = refusal
            return
        }
        hotKeyRefusal = nil
        hotKey = shortcut
        UserDefaults.standard.set(shortcut?.stored, forKey: Keys.hotKey)
    }

    /// At launch, and after recording let go of it.
    func applyHotKey() { hotKeyRefusal = GlobalHotKey.shared.apply(hotKey) }

    /// Hold off idle sleep while a supervised session is working.
    var keepAwake: Bool {
        didSet {
            UserDefaults.standard.set(keepAwake, forKey: Keys.keepAwake)
            KeepAwake.shared.reevaluate()
        }
    }

    var limitSettings: LimitAlertSettings {
        LimitAlertSettings(threshold: limitThreshold, unusedWeekly: unusedWeekly)
    }

    private enum Keys {
        static let threshold = "alertLimitThreshold"
        static let unusedWeekly = "alertUnusedWeekly"
        static let serviceStatus = "serviceStatusEnabled"
        static let serviceStatusNotify = "serviceStatusNotify"
        static let hotKey = "globalHotKey"
        static let keepAwake = "keepAwakeWhileWorking"
    }

    private init() {
        let defaults = UserDefaults.standard
        let threshold = defaults.object(forKey: Keys.threshold) as? Int ?? 90
        limitThreshold = LimitAlertLogic.thresholdChoices.contains(threshold) ? threshold : 90
        unusedWeekly = defaults.object(forKey: Keys.unusedWeekly) as? Bool ?? true
        serviceStatus = defaults.object(forKey: Keys.serviceStatus) as? Bool ?? true
        serviceStatusNotify = defaults.object(forKey: Keys.serviceStatusNotify) as? Bool ?? true
        hotKey = defaults.string(forKey: Keys.hotKey).flatMap(KeyShortcut.init(stored:))
        keepAwake = defaults.bool(forKey: Keys.keepAwake)
    }
}

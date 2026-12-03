import AppKit

/// WHAT THE STATUS ITEM SUMMONS BESIDES ITS POPOVER: the secondary-click menu, the update check and
/// the Settings window.
///
/// Split out of `StatusItemController` on 2026-08-15, unchanged: that file had grown past this
/// repo's 500-line limit while the summoning path inside it was being rewritten, and these are the
/// commands the item offers rather than the placement machinery being changed.
extension StatusItemController {
    /// The secondary-click menu: UsageBar's native one (BrimStatusMenu.swift).
    func showMenu(from button: NSStatusBarButton) {
        showBrimMenu(from: button)
    }

    /// Where every "show me UsageBar" lands (a tapped notification, an app reopen, the welcome
    /// flow): the menu bar panel, or Settings when the item is not on screen (a notch or a crowded
    /// bar hides it), so the request always ends on a window.
    static func openUsageSurface() {
        if shared?.openUsageSurfaceOnReopen() != true { openSettingsWindow() }
    }

    /// `-UsageBarStatusMenuCapture YES` (demo or dev builds only): pop the secondary-click menu at
    /// launch so it can be photographed without a synthesized click. `-UsageBarStatusMenuCapture alert`
    /// runs the Check for Updates item's own handler instead, for a shot of what a click shows.
    func showMenuForCaptureIfAsked() {
        let key = "UsageBarStatusMenuCapture"
        guard DemoUsage.isActive || BuildVariant.isDev, CaptureLaunch.carries(key),
              let button = statusItem?.button else { return }
        let clicksCheck = UserDefaults.standard.string(forKey: key)?.lowercased() == "alert"
        // Delayed: for the first moments of a launch the status item's button has no window on
        // screen, and then a strip not yet painted, so a menu popped early anchors to the wrong spot.
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            if clicksCheck { self.checkForUpdates() } else { self.showMenu(from: button) }
        }
    }

    /// A live updater checks for real, the same path as Settings' Check Now. A dormant one (a dev
    /// build has no feed) says so in a one-button alert rather than doing nothing; `CentredAlert`
    /// activates the app first, without which a menu-bar app's alert opens behind other apps.
    @objc private func checkForUpdates() {
        guard UpdateAvailability.shared.updaterActive else {
            let alert = NSAlert()
            alert.messageText = String(localized: "Development builds don't check for updates.",
                                       bundle: AppLocale.bundle)
            alert.addButton(withTitle: String(localized: "OK", bundle: AppLocale.bundle))
            _ = CentredAlert.run(alert)
            return
        }
        UpdaterController.shared.checkForUpdates()
    }

    @objc private func openSettings() {
        StatusItemController.openSettingsWindow()
    }

    /// Opens the settings window (a reliable custom NSWindow, not the flaky `Settings` scene action).
    static func openSettingsWindow() {
        SettingsWindowController.shared.show()
    }
}

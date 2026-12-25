import AppKit
import SwiftUI

/// Hosts the settings UI in a plain custom NSWindow (mirroring MainWindowController) instead of the
/// SwiftUI `Settings` scene. The scene's `showSettingsWindow:` action is unreliable for an LSUIElement
/// accessory app (and the selector name is OS-version-sensitive), which made the gear appear to hang.
///
/// Sizing: the user's. The window opens at `BrimSettingsMetrics.openingSize`, is dragged to any size
/// down to `minimumSize`, and comes back the size and in the place it was left. The page lays itself
/// out in whatever width there is and scrolls. `sizingOptions = []` keeps the view from being a
/// second size authority: two of them recursed the layout engine into a stack overflow once (see
/// PinnedPanelController).
@MainActor
final class SettingsWindowController {
    static let shared = SettingsWindowController()
    static let openAddAccountNotification = Notification.Name("usageBarOpenAddAccount")
    static var pendingAddAccount = false

    private(set) var window: NSWindow?
    private let toolbar = SettingsToolbar()
    private static let frameName = "BrimSettingsWindow.v2"
    /// Whether the window has a place of its own: one saved earlier, or the one it was opened in.
    private var hasPlace = false

    /// Restore-on-launch flag, mirroring MainWindowController: an update relaunch is quit +
    /// launch, and Settings is the LIKELIEST open window then (the update button lives in it).
    private nonisolated static let restoreKey = "restoreSettingsWindow"

    /// The ONE place that flag is written, and the one launch that does not write it.
    ///
    /// A CAPTURE LAUNCH MAY NOT LEAVE THE USER A WINDOW THEY DID NOT OPEN
    /// (`CaptureLaunch.mayRecordWindowState` carries the rule and what it is worth). This window is
    /// opened at launch by `-UsageBarSettingsCapture` so a row in it can be photographed, and every
    /// write below would otherwise be that photograph editing the app: the summon records "open",
    /// the tear-down records it again, and the next ordinary launch puts Settings up on its own.
    /// Suppressed in BOTH directions rather than only the true one, because the false is a write
    /// too: a capture that opens and closes this window would otherwise erase a restore the user
    /// really had.
    ///
    /// Its neighbour needs no such guard: no flag in the family opens the dashboard, so the only
    /// thing a capture launch can record about it is the state it restored it from.
    private nonisolated static func recordRestore(_ open: Bool) {
        guard CaptureLaunch.launchMayRecordWindowState else { return }
        UserDefaults.standard.set(open, forKey: restoreKey)
    }

    var isWindowVisible: Bool { window?.isVisible == true }

    /// Reopen the window at launch if it was up when the app last quit (see `restoreKey`).
    ///
    /// `activating`: the launch's one answer about taking the foreground, same as the dashboard's
    /// restore takes (CaptureLaunch.mayTakeForeground).
    func restoreAtLaunchIfNeeded(activating: Bool = true) {
        if UserDefaults.standard.bool(forKey: Self.restoreKey) {
            show(restoring: true, activating: activating)
        }
    }

    /// Whether the window is OPEN, which is not the same question as whether it is on screen: a
    /// miniaturized window answers `isVisible == false` (measured 2026-08-15: false while minimized,
    /// true again on deminiaturize, and `isMiniaturized` is what tells it from a window that was
    /// really closed). Asked separately from `isWindowVisible` because the other readers of that one
    /// - the Dock presence, the updater's "is anything on screen to interrupt" - genuinely mean on
    /// screen, and a window in the Dock interrupts nobody.
    var isWindowOpen: Bool { isWindowVisible || window?.isMiniaturized == true }

    /// Called at termination: tear-down closes must not read as the user dismissing the
    /// window, so re-record what is actually on screen for the next launch to restore.
    ///
    /// A minimized window counts as open: an update relaunch is quit + launch, and a window the user
    /// parked in the Dock is one they still have. It comes back on screen rather than back in the
    /// Dock, which is the side to be wrong on - the other one loses it entirely.
    func persistRestoreState() {
        Self.recordRestore(isWindowOpen)
    }

    func showAddAccount() {
        Self.pendingAddAccount = true
        show()
        NotificationCenter.default.post(name: Self.openAddAccountNotification, object: nil)
    }

    /// `restoring` = a launch-time restore: keep the autosaved frame instead of re-centering,
    /// so the window reappears where the user left it before the (update-driven) quit.
    ///
    /// `activating` = take the foreground, which every ordinary summon does because it is a click.
    /// The dev state preview passes false so that whether UsageBar comes forward is decided by how it
    /// was launched (`open` versus `open -g`) rather than overruled from in here.
    func show(restoring: Bool = false, activating: Bool = true) {
        StatusItemController.shared?.closePopover()
        if window == nil {
            // UsageBar's tabbed window; UsageBar's sidebar SettingsView stays in the tree, unreached.
            let hosting = NSHostingController(rootView: BrimSettingsView(
                store: .shared, settings: .shared, prefs: .shared,
                onTitle: { [weak self] in self?.window?.title = $0 }))
            hosting.sizingOptions = []   // manual sizing only - never a second authority
            let window = Self.makeWindow(hosting)
            // Not drawn (the tabs stand in the title row); the Window menu and Cmd-Tab show it.
            window.title = BrimSettingsNavigation.shared.tab.title
            // Dev flavour says so in the title bar strip, top right over the pane, visible from
            // every pane and not just About: the panel header's own tag, as a titlebar accessory.
            if BuildVariant.isDev || OverlayApp.menuBarEditionText != nil {
                let badge = NSHostingView(rootView: HStack(spacing: 6) {
                    if BuildVariant.isDev { UsageBarDevTagView() }
                    OverlayApp.titlebarEditionBadge
                }.padding(.trailing, 8))
                badge.frame.size = badge.fittingSize
                let accessory = NSTitlebarAccessoryViewController()
                accessory.view = badge
                accessory.layoutAttribute = .trailing
                window.addTitlebarAccessoryViewController(accessory)
            }
            // The glass runs under the title row, where the tabs stand beside the window's buttons.
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.titlebarSeparatorStyle = .none
            window.toolbar = toolbar.toolbar
            window.toolbarStyle = .unified
            window.isOpaque = false
            window.backgroundColor = .clear
            // Any empty spot moves the window, not only the title row.
            window.isMovableByWindowBackground = true
            window.collectionBehavior.insert(.fullScreenNone)
            window.isReleasedWhenClosed = false
            window.contentMinSize = BrimSettingsMetrics.minimumSize
            window.setContentSize(BrimSettingsMetrics.openingSize)
            hasPlace = window.setFrameUsingName(Self.frameName)
            // A capture launch leaves the user's window where they put it (`recordRestore`).
            if CaptureLaunch.launchMayRecordWindowState { window.setFrameAutosaveName(Self.frameName) }
            ActivationPolicy.track(window)
            NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification, object: window, queue: .main
            ) { _ in
                // Quit-time tear-down also closes the window; only a close while the app keeps
                // running is the user dismissing it (Sparkle-relaunch lesson, see AppDelegate).
                Task { @MainActor in
                    if !AppTermination.inProgress { Self.recordRestore(false) }
                }
            }
            self.window = window
        }
        place(restoring: restoring)
        Self.recordRestore(true)
        ActivationPolicy.promote()   // a visible Settings window earns a Dock / Cmd-Tab presence
        // The promotion above is unconditional on purpose: Cmd-Tab presence is how a window is
        // found again, and withholding it from a window nobody activated is the wrong half to
        // withhold. Only the foreground is the caller's call - and `orderFront` rather than
        // `makeKeyAndOrderFront` when it is not ours to take, so a background launch does not pull
        // first responder out of whatever the user is typing into.
        if activating {
            NSApp.activate(ignoringOtherApps: true)
            window?.makeKeyAndOrderFront(nil)
        } else {
            window?.orderFront(nil)
        }
        // Nothing starts focused (same rule as `bringToFrontIfVisible`): AppKit hands the first
        // text field the focus as the window comes up, which put a caret in the Launch pane's
        // fallback-args field on every open. A turn later, after that hand-off has happened.
        DispatchQueue.main.async { [weak self] in self?.window?.makeFirstResponder(nil) }
    }

    /// Bring the (already open) window along when another UsageBar window takes the stage - macOS
    /// only fronts the key window on activation, which buried Settings under other apps the
    /// moment Sparkle's update alert appeared out of it.
    func bringToFrontIfVisible() {
        if window?.isVisible == true { window?.orderFront(nil) }
        // Nothing should start focused: an auto-focused rename field opens the window with a loud
        // blue focus ring on a random account.
        window?.makeFirstResponder(nil)
    }

    /// Summoned windows follow the user (`NSWindow.summonShouldFollowPointer` states the whole rule),
    /// and this one also keeps the place the user gave it: it comes back there while that is on the
    /// display they are at, and in the middle of their display otherwise. A window that is key is one
    /// they are working in, and is never moved.
    private func place(restoring: Bool) {
        guard let window, restoring || window.summonShouldFollowPointer else { return }
        let pointer = restoring ? nil : NSScreen.pointerScreen
        let moves = !hasPlace || pointer.map { !window.stands(on: $0) } ?? false
        // Fitted before it is placed: a window sized on a large display may be going to a small one.
        if let visible = ((moves ? pointer : nil) ?? window.screen ?? NSScreen.main)?.visibleFrame.size {
            let size = NSSize(width: min(window.frame.width, visible.width), height: min(window.frame.height, visible.height))
            if size != window.frame.size { window.setFrame(NSRect(origin: window.frame.origin, size: size), display: false) }
        }
        if moves { window.centerOnPointerScreen() }
        window.clampOnScreen()
        hasPlace = true
    }
}

extension SettingsWindowController {
    /// A capture launch runs in the background, so its window is never key and every switch in it
    /// draws grey, which on a review shot reads as "all switched off". Debug captures get a window
    /// that reports itself key and main so the controls draw as they do in front of the user.
    fileprivate static func makeWindow(_ hosting: NSViewController) -> NSWindow {
        #if DEBUG
        if SettingsCaptureLaunch.isActive { return CaptureKeyWindow(contentViewController: SettingsGlassController(content: hosting)) }
        #endif
        return NSWindow(contentViewController: SettingsGlassController(content: hosting))
    }
}

#if DEBUG
private final class CaptureKeyWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
    // Switches ask AppKit's own active-appearance queries rather than isKeyWindow; these are the
    // selectors NSWindow answers them with (listed from the runtime, macOS 27).
    @objc func _hasActiveAppearance() -> Bool { true }
    @objc func _hasActiveAppearanceIgnoringKeyFocus() -> Bool { true }
    @objc func _hasActiveControls() -> Bool { true }
    @objc func _hasKeyAppearance() -> Bool { true }
    @objc func hasKeyAppearance() -> Bool { true }
}
#endif

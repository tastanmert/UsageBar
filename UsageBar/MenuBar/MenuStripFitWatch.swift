import AppKit

/// Keeps the menu bar strip on screen: when macOS hides it for want of room, it is drawn a size
/// smaller (`MenuStripFit`) until it shows.
extension StatusItemController {
    /// The strip on the button: its width at every size, and the size it is drawn at.
    static var strip: (widths: [Double], step: Int)?
    private static var fit = MenuStripFit()
    /// When even the smallest size stayed hidden. Nothing is tried for a minute after that, or
    /// until the item is seen again.
    private static var fitPaused: Date?
    private static var fitCheck: DispatchWorkItem?
    private static var fitObservers: [NSObjectProtocol] = []

    static func fittedStrip(_ segments: [BrimMenuSelection.Segment], style: BrimMenuStrip.Style) -> NSImage {
        let widths = BrimMenuStrip.widths(segments, style: style)
        let step = fit.step(widths: widths, now: Date())
        strip = (widths, step)
        return BrimMenuStrip.image(segments, style: style, size: BrimMenuStrip.Size.all[step])
    }

    func watchStripFit(_ button: NSStatusBarButton) {
        if Self.fitObservers.isEmpty, let window = button.window {
            let startOver: @Sendable (Notification) -> Void = { [weak self] _ in
                MainActor.assumeIsolated {
                    Self.fit.forget()
                    self?.redrawStrip()
                }
            }
            Self.fitObservers = [
                NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification,
                                                       object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.checkStripFitSoon() }
                },
                NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                       object: nil, queue: .main, using: startOver),
                NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification,
                                                                  object: nil, queue: .main, using: startOver),
            ]
        }
        checkStripFitSoon()
    }

    private func redrawStrip() {
        guard Self.strip != nil else { return }
        Self.forgetBrimFace()
        updateButton()
    }

    /// Half a second later, when the menu bar has laid itself out.
    private func checkStripFitSoon() {
        Self.fitCheck?.cancel()
        let check = DispatchWorkItem { [weak self] in self?.checkStripFit() }
        Self.fitCheck = check
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: check)
    }

    private func checkStripFit() {
        guard let strip = Self.strip, let window = statusItem?.button?.window else { return }
        guard !window.occlusionState.contains(.visible) else { Self.fitPaused = nil; return }
        let now = Date()
        if let paused = Self.fitPaused, now.timeIntervalSince(paused) < 60 { return }
        guard Self.menuBarIsUp(over: window.frame.midX) else { return }
        let smaller = Self.fit.wasHidden(width: strip.widths[strip.step], widths: strip.widths, now: now)
        Self.fitPaused = smaller ? nil : now
        redrawStrip()
    }

    /// Whether the menu bar itself is on screen there; a full-screen app takes the whole of it away.
    private static func menuBarIsUp(over x: CGFloat) -> Bool {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return windows.contains { window in
            guard window[kCGWindowLayer as String] as? Int == Int(CGWindowLevelForKey(.mainMenuWindow)),
                  let bounds = (window[kCGWindowBounds as String] as? NSDictionary).flatMap({ CGRect(dictionaryRepresentation: $0) })
            else { return false }
            return bounds.minX <= x && x <= bounds.maxX
        }
    }
}

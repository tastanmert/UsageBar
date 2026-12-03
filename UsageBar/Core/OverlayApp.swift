import SwiftUI
import UserNotifications

// What a private build adds to the app. The public build adds nothing.
#if !USAGEBAR_OVERLAY
enum OverlayApp {
    @MainActor static func didFinishLaunching() {}
    @MainActor static func panelAppeared() {}
    @MainActor static func panelDisappeared() {}
    /// Notification categories a private build registers, and the handler for their buttons (true when
    /// the notification was one of its own).
    @MainActor static var notificationCategories: [UNNotificationCategory] { [] }
    nonisolated static func handleNotification(category: String, action: String) -> Bool { false }
    /// A line a private build adds to the menu-bar item's hover; non-nil also puts a small mark
    /// beside the strip.
    @MainActor static var statusItemNote: String? { nil }
    /// Set by the status item; a private build calls it when its note changes.
    @MainActor static var statusItemChanged: (() -> Void)?
    /// Small text a private build adds after the menu-bar strip's DEV tag (drawn as the same outlined
    /// tag); nil in the public build.
    @MainActor static var menuBarEditionText: String? { nil }
    /// What a private build says in place of the public GitHub download pointer when the build has
    /// no update feed; non-nil also drops the link beside the version. Nil keeps the public wording.
    @MainActor static var noUpdateNote: String? { nil }
    /// The edition badge in the Settings window's title bar; the public build shows none.
    @MainActor @ViewBuilder static var titlebarEditionBadge: some View { EmptyView() }
    /// What a private build says in the first-run welcome window's opening title and sentence; nil keeps
    /// the public wording.
    @MainActor static var welcomeTitle: String? { nil }
    @MainActor static var welcomeSubtitle: String? { nil }
    /// A mark a private build shows after that title; the public build shows none.
    @MainActor @ViewBuilder static var welcomeTitleBadge: some View { EmptyView() }
}

#endif

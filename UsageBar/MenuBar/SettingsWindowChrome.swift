import AppKit
import SwiftUI

/// The Settings window's ground: the panel's own Liquid Glass, with the SwiftUI page inside it.
/// The window clips it to its own corners, so the glass has none of its own. Before macOS 26 it is
/// the popover's material. Either follows Reduce Transparency by itself.
final class SettingsGlassController: NSViewController {
    init(content: NSViewController) {
        super.init(nibName: nil, bundle: nil)
        addChild(content)
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = 0
            glass.contentView = content.view
            view = glass
        } else {
            let effect = NSVisualEffectView()
            effect.material = .popover
            effect.blendingMode = .behindWindow
            effect.state = .active
            content.view.frame = effect.bounds
            content.view.autoresizingMask = [.width, .height]
            effect.addSubview(content.view)
            view = effect
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

/// The window's title row: the tabs in the middle, beside the window's own buttons. A real toolbar
/// item, because the page's scroll view reaches up under the title row and takes the clicks of
/// anything SwiftUI draws there.
@MainActor
final class SettingsToolbar: NSObject, NSToolbarDelegate {
    private static let tabs = NSToolbarItem.Identifier("tabs")
    /// The toolbar holds its delegate weakly, so the window's controller keeps this object.
    let toolbar = NSToolbar(identifier: "BrimSettings")

    override init() {
        super.init()
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        if #available(macOS 15.0, *) { toolbar.allowsDisplayModeCustomization = false }
        toolbar.centeredItemIdentifiers = [Self.tabs]
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [Self.tabs] }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [Self.tabs] }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: identifier)
        let tabs = NSHostingView(rootView: BrimSettingsTabBar(navigation: .shared, settings: .shared))
        // No size of its own beside the two limits: with one, the toolbar drops the item from a
        // window it does not fit instead of narrowing it.
        tabs.sizingOptions = [.minSize, .maxSize]
        item.view = tabs
        item.isBordered = false
        return item
    }
}

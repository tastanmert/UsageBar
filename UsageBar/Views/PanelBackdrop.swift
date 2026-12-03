import AppKit
import SwiftUI

/// The surface the pick panel draws under its content: the glass the user asked for, or a plain
/// window background when they did not (or when the system says no to transparency). Moved here
/// from the retired pinned panel, its only other user.
struct PanelBackdrop: View {
    @Bindable var settings: SettingsStore
    var cornerRadius: CGFloat? = 12

    var body: some View {
        if settings.isPanelTranslucent,
           !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
            GlassBackdrop(cornerRadius: cornerRadius)
                .overlay {
                    if let cornerRadius {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(PanelStyle.glassTint)
                    } else {
                        PanelStyle.glassTint
                    }
                }
        } else if let cornerRadius {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(PanelStyle.panelSolid)
        } else {
            PanelStyle.panelSolid
        }
    }
}

private struct GlassBackdrop: NSViewRepresentable {
    var cornerRadius: CGFloat?

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        if let cornerRadius { view.maskImage = Self.roundedMask(cornerRadius: cornerRadius) }
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}

    /// A stretchable rounded-corner mask (9-slice) so the blur region itself gets rounded corners.
    private static func roundedMask(cornerRadius: CGFloat) -> NSImage {
        let edge = cornerRadius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: cornerRadius, left: cornerRadius,
                                       bottom: cornerRadius, right: cornerRadius)
        image.resizingMode = .stretch
        return image
    }
}

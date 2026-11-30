import AppKit
import SwiftUI

/// Small non-activating panel for floating glass pieces: Shake-to-Act bubbles,
/// the hidden menu-bar icons bar, toasts. Fixed size per show; content animates inside.
final class FloatingGlassPanel: NSPanel {
    init(size: CGSize) {
        super.init(contentRect: CGRect(origin: .zero, size: size),
                   styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
                   backing: .buffered, defer: true)
        isFloatingPanel = true
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovable = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func host<V: View>(_ view: V) {
        let host = NotchHostingView(rootView: view)
        host.frame = CGRect(origin: .zero, size: frame.size)
        host.autoresizingMask = [.width, .height]
        contentView = host
    }

    /// Show without activating Goble Notch or stealing focus.
    func present(at origin: CGPoint) {
        setFrameOrigin(origin)
        orderFrontRegardless()
    }
}

import AppKit
import SwiftUI

/// Borderless, non-activating panel. Never becomes the active app, so typing in the
/// frontmost app is never interrupted (profiling checklist item 5).
final class NotchPanel: NSPanel {
    init(contentRect: CGRect) {
        super.init(contentRect: contentRect,
                   styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1) // above the menu bar
        // .transient = macOS hides the window during Mission Control / App Exposé / Spaces
        // switching (".stationary" would keep it drawn on top of the Spaces bar).
        collectionBehavior = [.canJoinAllSpaces, .transient, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false                // shadows are drawn by SwiftUI on fixed-size pieces only
        isMovable = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        animationBehavior = .none
        ignoresMouseEvents = true        // click-through until the notch is open
        becomesKeyOnlyIfNeeded = true
    }

    // Key only when a text field inside needs it (e.g. Apps search); never main.
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Hosting view that reacts to the first click even though the panel is not key.
final class NotchHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    required init(rootView: Content) {
        super.init(rootView: rootView)
        // SwiftUI must never drive the window size; the panel is fixed.
        sizingOptions = []
        wantsLayer = true
        layer?.backgroundColor = .clear
    }

    @MainActor required dynamic init?(coder: NSCoder) { fatalError() }
}

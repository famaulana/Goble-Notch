import AppKit
import SwiftUI

/// One panel + view model per screen.
@MainActor
final class NotchWindowController {
    let model: NotchViewModel
    private let panel: NotchPanel
    private let dropTarget: NotchDropTargetView
    /// An app is full screen on this display (Settings → General → Hide in full screen).
    private(set) var fullScreenHidden = false
    /// A shortcut opened the notch over the full-screen app; re-hide once it closes.
    private var overrideShown = false
    /// The panel is ordered out; nothing may bring it back except show().
    private var panelHidden = false
    private var rehideTask: Task<Void, Never>?

    init(screen: NSScreen, env: AppEnvironment) {
        let geometry = NotchGeometry.make(for: screen)
        let model = NotchViewModel(geometry: geometry, env: env)
        let panel = NotchPanel(contentRect: geometry.panelFrame)
        self.model = model
        self.panel = panel

        let host = NotchHostingView(rootView: NotchRootView(model: model).environment(env))
        host.frame = CGRect(origin: .zero, size: geometry.panelFrame.size)
        host.autoresizingMask = [.width, .height]

        // The AppKit drop target is the panel's content view and the SwiftUI host is its child.
        // AppKit walks up from the view under the cursor to the first view registered for the
        // dragged type, so drops land here with the full NSDraggingInfo (file URLs + modifier
        // flags for ⌥ aggressive / ⇧ keep original) while clicks still go to SwiftUI.
        // Rule: never add SwiftUI .onDrop inside the notch, or it would shadow this view.
        dropTarget = NotchDropTargetView(frame: host.bounds)
        dropTarget.onDrop = { [weak model] urls, modifiers in
            guard let model else { return false }
            let zone = model.hoveredDropZone ?? .keep
            // Convert asks "to what?" when there's more than one sensible format.
            if zone == .convert, FileActionCatalog.convertTargets(for: urls).count > 1 {
                model.askConvert(urls)
                return true
            }
            model.env.handleNotchDrop(urls: urls, zone: zone, modifiers: modifiers)
            model.close()
            return true
        }

        dropTarget.addSubview(host)
        panel.contentView = dropTarget

        model.onInteractivityChange = { [weak panel] interactive in
            panel?.ignoresMouseEvents = !interactive
        }
        model.onKeyFocusChange = { [weak self, weak panel] key in
            guard let panel, self?.panelHidden != true else { return }
            if key {
                panel.makeKey()   // non-activating: the other app stays frontmost
            } else if panel.isKeyWindow {
                // Hand keyboard focus back to the app the user was in (for the ⌘V paste).
                panel.orderOut(nil)
                panel.orderFrontRegardless()
            }
        }
        model.onPresentationChange = { [weak self] new in
            guard new == .closed else { return }
            self?.overrideEnded()
        }
        panel.orderFrontRegardless()
    }

    // MARK: Hide in full screen

    func setFullScreenHidden(_ hidden: Bool) {
        guard hidden != fullScreenHidden else { return }
        fullScreenHidden = hidden
        if hidden {
            if !overrideShown { hide() }     // open by shortcut: re-hidden when it closes
        } else {
            overrideShown = false
            rehideTask?.cancel()
            show()
        }
    }

    /// A shortcut (⌥⌘Space, ⌥⌘V, menu bar icon) wants this notch: bring it back for this one
    /// opening even though an app is full screen here.
    func revealForShortcut() {
        guard fullScreenHidden else { return }
        rehideTask?.cancel()
        overrideShown = true
        show()
    }

    private func overrideEnded() {
        guard overrideShown else { return }
        rehideTask?.cancel()
        // Let the close spring play before the panel goes away.
        rehideTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled, let self, self.model.presentation == .closed else { return }
            self.overrideShown = false
            if self.fullScreenHidden { self.hide() }
        }
    }

    private func hide() {
        if model.presentation != .closed { model.close() }
        model.suppressed = true
        panelHidden = true
        panel.orderOut(nil)
    }

    private func show() {
        model.suppressed = false
        panelHidden = false
        panel.orderFrontRegardless()
    }

    func pointer(_ event: PointerEvent) { model.pointer(event) }

    func update(screen: NSScreen) {
        let g = NotchGeometry.make(for: screen)
        model.updateGeometry(g)
        panel.setFrame(g.panelFrame, display: false) // only on screen change, never per frame
    }

    func tearDown() {
        rehideTask?.cancel()
        panel.orderOut(nil)
    }
}

/// Panel content view that receives file drops for the whole notch.
final class NotchDropTargetView: NSView {
    var onDrop: (([URL], NSEvent.ModifierFlags) -> Bool)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = sender.draggingPasteboard.readObjects(
            forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        guard !urls.isEmpty else { return false }
        return onDrop?(urls, NSEvent.modifierFlags) ?? false
    }
}

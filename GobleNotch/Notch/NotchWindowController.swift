import AppKit
import SwiftUI

/// One panel + view model per screen.
@MainActor
final class NotchWindowController {
    let model: NotchViewModel
    private let panel: NotchPanel
    private let dropTarget: NotchDropTargetView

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
        model.onKeyFocusChange = { [weak panel] key in
            guard let panel else { return }
            if key {
                panel.makeKey()   // non-activating: the other app stays frontmost
            } else if panel.isKeyWindow {
                // Hand keyboard focus back to the app the user was in (for the ⌘V paste).
                panel.orderOut(nil)
                panel.orderFrontRegardless()
            }
        }
        panel.orderFrontRegardless()
    }

    func pointer(_ event: PointerEvent) { model.pointer(event) }

    func update(screen: NSScreen) {
        let g = NotchGeometry.make(for: screen)
        model.updateGeometry(g)
        panel.setFrame(g.panelFrame, display: false) // only on screen change, never per frame
    }

    func tearDown() { panel.orderOut(nil) }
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

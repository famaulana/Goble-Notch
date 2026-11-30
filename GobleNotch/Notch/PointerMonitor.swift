import AppKit

enum PointerEvent {
    case moved(CGPoint)
    case down(CGPoint)
    /// `isFileDrag` is true only when the drag pasteboard holds file URLs.
    case dragged(CGPoint, isFileDrag: Bool)
    case released(CGPoint)
}

/// The ONE global + local mouse monitor in the app (no timers, no polling).
/// Hover, drag-to-notch and shake detection all hang off this.
@MainActor
final class PointerMonitor {
    typealias Handler = (PointerEvent) -> Void

    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var handlers: [UUID: Handler] = [:]

    private var dragChangeCount = 0
    private var dragIsFile: Bool?
    /// Drags that begin inside Goble Notch (dragging out of the shelf) are not "incoming files".
    var dragStartedInsideApp = false

    func start() {
        guard globalMonitor == nil else { return }
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .leftMouseDown, .leftMouseUp]
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
            return event
        }
    }

    func stop() {
        if let g = globalMonitor { NSEvent.removeMonitor(g) }
        if let l = localMonitor { NSEvent.removeMonitor(l) }
        globalMonitor = nil
        localMonitor = nil
    }

    @discardableResult
    func subscribe(_ handler: @escaping Handler) -> UUID {
        let id = UUID()
        handlers[id] = handler
        return id
    }

    func unsubscribe(_ id: UUID) { handlers[id] = nil }

    private func handle(_ event: NSEvent) {
        let point = NSEvent.mouseLocation
        let pointerEvent: PointerEvent
        switch event.type {
        case .leftMouseDown:
            dragChangeCount = NSPasteboard(name: .drag).changeCount
            dragIsFile = nil
            dragStartedInsideApp = event.window is NotchPanel || event.window is FloatingGlassPanel
            pointerEvent = .down(point)
        case .leftMouseDragged:
            pointerEvent = .dragged(point, isFileDrag: resolveFileDrag())
        case .leftMouseUp:
            dragIsFile = nil
            pointerEvent = .released(point)
        default:
            pointerEvent = .moved(point)
        }
        for handler in handlers.values { handler(pointerEvent) }
    }

    /// Reads the drag pasteboard at most once per drag, and only after it changed since
    /// mouse-down (window moves and text selections never write file URLs).
    private func resolveFileDrag() -> Bool {
        if dragStartedInsideApp { return false }
        if let known = dragIsFile { return known }
        let pasteboard = NSPasteboard(name: .drag)
        guard pasteboard.changeCount != dragChangeCount else { return false }
        let isFile = pasteboard.types?.contains(.fileURL) ?? false
        dragIsFile = isFile
        return isFile
    }

    /// File URLs of the drag in progress (for context-aware Shake-to-Act zones).
    func currentDragURLs() -> [URL] {
        let pb = NSPasteboard(name: .drag)
        return (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    }
}

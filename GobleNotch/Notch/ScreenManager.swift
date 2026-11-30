import AppKit

/// Owns one NotchWindowController per eligible screen and routes pointer events.
/// Rebuilds on lid close, display plug/unplug and resolution changes.
@MainActor
final class ScreenManager {
    private let env: AppEnvironment
    private var controllers: [CGDirectDisplayID: NotchWindowController] = [:]
    private var observer: NSObjectProtocol?

    init(env: AppEnvironment) { self.env = env }

    func start() {
        rebuild()
        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleRebuild() }
        }
        env.pointer.subscribe { [weak self] event in self?.route(event) }
    }

    /// Toggle the notch on the screen under the cursor (hotkey / menu bar icon).
    func toggleUnderCursor() {
        controllerUnderCursor()?.model.toggle()
    }

    /// ⌥⌘V: open the Clipboard page on the screen under the cursor.
    func showClipboard() {
        controllerUnderCursor()?.model.openPinned(on: .clipboard)
    }

    /// An agent asks for permission: show the Agents page on the screen with the cursor,
    /// without taking the keyboard away from whatever the user is typing in.
    func showAgents() {
        guard let model = controllerUnderCursor()?.model, !model.isOpen else { return }
        model.openPinned(on: .agents, takeFocus: false)
    }

    func controllerUnderCursor() -> NotchWindowController? {
        let p = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(p) }) else { return nil }
        return controllers[screen.displayID]
    }

    private var rebuildTask: Task<Void, Never>?

    /// Screen metrics (notch size, safe area) can still be stale when the notification
    /// fires after a resolution/scaling change, so rebuild now and again once they settle.
    private func scheduleRebuild() {
        rebuild()
        rebuildTask?.cancel()
        rebuildTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            self?.rebuild()
        }
    }

    func rebuild() {
        let wanted = eligibleScreens()
        let wantedIDs = Set(wanted.map(\.displayID))

        for (id, c) in controllers where !wantedIDs.contains(id) {
            c.tearDown()
            controllers[id] = nil
        }
        for screen in wanted {
            if let existing = controllers[screen.displayID] {
                existing.update(screen: screen)
            } else {
                controllers[screen.displayID] = NotchWindowController(screen: screen, env: env)
            }
        }
        for screen in wanted {
            let g = NotchGeometry.make(for: screen)
            Log.notch.info("Screen \(g.screenID, privacy: .public): frame \(g.screenFrame.debugDescription, privacy: .public), notch \(g.hasNotch, privacy: .public) \(g.closedSize.width, privacy: .public)x\(g.closedSize.height, privacy: .public), menu bar \(g.menuBarHeight, privacy: .public)")
        }
    }

    private func eligibleScreens() -> [NSScreen] {
        let screens = NSScreen.screens
        let skipNonNotch = env.settings.nonNotchStyle == .hotkeyOnly
        let filtered: [NSScreen]
        switch env.settings.displayMode {
        case .builtInOnly:
            let builtIn = screens.filter { CGDisplayIsBuiltin($0.displayID) != 0 }
            filtered = builtIn.isEmpty ? Array(screens.prefix(1)) : builtIn   // clamshell → main
        case .mainDisplay:
            filtered = Array(screens.prefix(1))
        case .allDisplays, .cursorDisplay:
            filtered = screens
        }
        return skipNonNotch ? filtered.filter { $0.safeAreaInsets.top > 0 } : filtered
    }

    private func route(_ event: PointerEvent) {
        // Each notch only cares about events on its own screen; cheap rect checks.
        for c in controllers.values { c.pointer(event) }
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
}

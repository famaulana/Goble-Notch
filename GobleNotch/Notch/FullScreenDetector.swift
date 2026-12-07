import AppKit

/// Finds the displays where an app is full screen (movie, game, presentation), so the notch
/// can get out of the way there. Pure rule (`fullScreenDisplays`) + a thin system snapshot.
///
/// Uses only window bounds/layer/owner PID from CGWindowListCopyWindowInfo, which needs no
/// Screen Recording permission (never read kCGWindowName). visibleFrame / menuBarVisible are
/// not used: they lie with an auto-hiding menu bar and on external displays.
enum FullScreenDetector {
    /// One on-screen window. `bounds` is in CG global coordinates (origin top-left of the
    /// primary display, y grows downward).
    struct WindowInfo: Equatable {
        var pid: pid_t
        var layer: Int
        var bounds: CGRect
    }

    /// One display. `frame` in CG global coordinates; `topInset` = how far below the top a
    /// full-screen window may start (notch Macs place full-screen apps below the notch).
    struct ScreenInfo: Equatable {
        var id: CGDirectDisplayID
        var frame: CGRect
        var topInset: CGFloat
    }

    /// How the system is set up (read on every evaluation).
    struct Environment: Equatable {
        /// System Settings → Desktop & Dock → "Displays have separate Spaces".
        var separateSpaces = true
        /// "Automatically hide and show the menu bar: Always" (`_HIHideMenuBar`).
        var menuBarAlwaysHidden = false
    }

    /// kCGMainMenuWindowLevel: the per-display "Menubar" window of the Window Server.
    static let menuBarLayer = 24
    static let tolerance: CGFloat = 1

    /// A display counts as full screen when
    ///   • its menu bar window is not on screen (a full-screen Space hides it; a maximized
    ///     window with a hidden Dock has the same bounds on notch Macs but keeps the menu bar), and
    ///   • the FIRST normal-layer (0) window of another app that touches the display, in
    ///     front-to-back order, covers it edge to edge: left, right, bottom within 1 pt, top at
    ///     the screen top or just below the notch/menu-bar band.
    /// `windows` must be front-to-back (CGWindowList order). `screens.first` is the primary.
    ///
    /// Without separate Spaces only secondary displays lose their menu bar window, so only
    /// the primary is evaluated. With the menu bar always auto-hidden the menu-bar signal is
    /// meaningless, so only an EXACT full-frame window counts (residual risk: a window
    /// zoomed to fill the whole screen with the Dock hidden).
    static func fullScreenDisplays(windows: [WindowInfo], screens: [ScreenInfo], ownPID: pid_t,
                                   environment: Environment = .init()) -> Set<CGDirectDisplayID> {
        Set(screens.enumerated()
            .filter { i, s in
                (environment.separateSpaces || i == 0)
                    && coveringWindow(on: s, windows: windows, ownPID: ownPID, environment: environment) != nil
            }
            .map { $0.element.id })
    }

    /// The window that makes `screen` full screen, or nil.
    static func coveringWindow(on screen: ScreenInfo, windows: [WindowInfo], ownPID: pid_t,
                               environment: Environment = .init()) -> WindowInfo? {
        let strict = environment.menuBarAlwaysHidden
        if !strict, menuBarVisible(on: screen, windows: windows, ownPID: ownPID) { return nil }
        guard let front = windows.first(where: { $0.layer == 0 && $0.pid != ownPID && touches($0, screen) })
        else { return nil }
        return covers(front, screen, topInset: strict ? 0 : screen.topInset) ? front : nil
    }

    static func menuBarVisible(on screen: ScreenInfo, windows: [WindowInfo], ownPID: pid_t) -> Bool {
        let f = screen.frame
        let t = tolerance
        return windows.contains { w in
            w.layer == menuBarLayer && w.pid != ownPID && w.bounds.height > 0
                && abs(w.bounds.minY - f.minY) <= t
                && w.bounds.midX >= f.minX && w.bounds.midX <= f.maxX
        }
    }

    /// Overlaps the display by more than a hairline (full-screen apps park a title-bar
    /// window just above the screen, touching its top edge).
    private static func touches(_ w: WindowInfo, _ screen: ScreenInfo) -> Bool {
        let i = w.bounds.intersection(screen.frame)
        return !i.isNull && i.width > tolerance && i.height > tolerance
    }

    private static func covers(_ w: WindowInfo, _ screen: ScreenInfo, topInset: CGFloat) -> Bool {
        let f = screen.frame
        let b = w.bounds
        let t = tolerance
        return abs(b.minX - f.minX) <= t
            && abs(b.maxX - f.maxX) <= t
            && abs(b.maxY - f.maxY) <= t
            && b.minY >= f.minY - t
            && b.minY <= f.minY + topInset + t
            && b.height >= f.height - topInset - t
    }

    /// Which controllers must hide / show when the full-screen set changes.
    static func transitions(from old: Set<CGDirectDisplayID>, to new: Set<CGDirectDisplayID>)
        -> (hide: Set<CGDirectDisplayID>, show: Set<CGDirectDisplayID>) {
        (new.subtracting(old), old.subtracting(new))
    }

    // MARK: System snapshot (impure)

    @MainActor
    static func snapshot() -> (windows: [WindowInfo], screens: [ScreenInfo], ownPID: pid_t, environment: Environment) {
        let raw = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        let windows: [WindowInfo] = raw.compactMap { d in
            guard let pid = d[kCGWindowOwnerPID as String] as? Int,
                  let layer = d[kCGWindowLayer as String] as? Int,
                  let dict = d[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dict as CFDictionary) else { return nil }
            return WindowInfo(pid: pid_t(pid), layer: layer, bounds: bounds)
        }
        let menuBar = NSStatusBar.system.thickness
        let screens = NSScreen.screens.map { s in
            ScreenInfo(id: s.displayID, frame: CGDisplayBounds(s.displayID),
                       topInset: max(s.safeAreaInsets.top, menuBar))
        }
        let hideMenuBar = CFPreferencesCopyAppValue("_HIHideMenuBar" as CFString, kCFPreferencesAnyApplication) as? Bool ?? false
        let env = Environment(separateSpaces: NSScreen.screensHaveSeparateSpaces, menuBarAlwaysHidden: hideMenuBar)
        return (windows, screens, ProcessInfo.processInfo.processIdentifier, env)
    }

    /// Evaluates the current system state. With `defaults write app.goble.GobleNotch
    /// debugFullScreen -bool YES` it logs one line per evaluation (Console, subsystem app.goble).
    @MainActor
    static func current() -> Set<CGDirectDisplayID> {
        let s = snapshot()
        let ids = fullScreenDisplays(windows: s.windows, screens: s.screens, ownPID: s.ownPID, environment: s.environment)
        if UserDefaults.standard.bool(forKey: "debugFullScreen") {
            let parts = s.screens.map { screen -> String in
                let menu = menuBarVisible(on: screen, windows: s.windows, ownPID: s.ownPID)
                let hit = coveringWindow(on: screen, windows: s.windows, ownPID: s.ownPID, environment: s.environment)
                return "display \(screen.id) frame \(screen.frame) inset \(screen.topInset) menuBar \(menu ? "visible" : "hidden") → "
                    + (ids.contains(screen.id) ? "FULL SCREEN (window \(hit?.bounds ?? .zero))" : "normal")
            }
            let line = "FullScreen: separateSpaces \(s.environment.separateSpaces) menuBarAlwaysHidden \(s.environment.menuBarAlwaysHidden) · "
                + parts.joined(separator: " | ")
            Log.notch.notice("\(line, privacy: .public)")
            print(line)
        }
        return ids
    }
}

/// Re-checks full-screen state on system events only (no timers, no polling):
/// Space switch, app activation, display changes, wake/unlock.
@MainActor
final class FullScreenWatcher {
    private let onChange: @MainActor (Set<CGDirectDisplayID>) -> Void
    private let evaluate: @MainActor () -> Set<CGDirectDisplayID>
    // nonisolated(unsafe): only touched on the main actor, plus deinit (the last reference).
    nonisolated(unsafe) private var tokens: [(NotificationCenter, NSObjectProtocol)] = []
    nonisolated(unsafe) private var recheck: Task<Void, Never>?

    init(evaluate: (() -> Set<CGDirectDisplayID>)? = nil,
         onChange: @escaping (Set<CGDirectDisplayID>) -> Void) {
        self.evaluate = evaluate ?? { FullScreenDetector.current() }
        self.onChange = onChange
    }

    deinit {
        for (center, token) in tokens { center.removeObserver(token) }
        recheck?.cancel()
    }

    var isRunning: Bool { !tokens.isEmpty }

    func start() {
        guard tokens.isEmpty else { return }
        let ws = NSWorkspace.shared.notificationCenter
        let dn = DistributedNotificationCenter.default()
        func watch(_ center: NotificationCenter, _ name: Notification.Name) {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.schedule() }
            }
            tokens.append((center, token))
        }
        watch(ws, NSWorkspace.activeSpaceDidChangeNotification)
        watch(ws, NSWorkspace.didActivateApplicationNotification)
        watch(ws, NSWorkspace.screensDidWakeNotification)
        watch(ws, NSWorkspace.sessionDidBecomeActiveNotification)
        watch(.default, NSApplication.didChangeScreenParametersNotification)
        watch(dn, .init("com.apple.screenIsUnlocked"))
        schedule()
    }

    func stop() {
        for (center, token) in tokens { center.removeObserver(token) }
        tokens = []
        recheck?.cancel()
        recheck = nil
    }

    /// Evaluate on the next main turn, then again after ~0.5 s and ~1.2 s: the window list
    /// lags the notification while the full-screen enter/exit animation (~0.7 s) runs.
    /// A new schedule cancels the pending re-checks.
    func schedule() {
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.run() }
        }
        recheck?.cancel()
        recheck = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            self?.run()
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            self?.run()
        }
    }

    private func run() {
        guard isRunning else { return }
        onChange(evaluate())
    }
}

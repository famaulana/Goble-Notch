import AppKit
import Observation

/// Composition root: every feature module is created once here and shared by all notches.
/// Views read it with `@Environment(AppEnvironment.self)`.
@Observable
@MainActor
final class AppEnvironment {
    let settings = AppSettings()
    @ObservationIgnored let pointer = PointerMonitor()
    /// Set by AppDelegate: rebuilds notch panels when display settings change.
    @ObservationIgnored var onDisplaySettingsChanged: (() -> Void)?
    /// Set by AppDelegate: re-registers global shortcuts after they're changed in Settings.
    @ObservationIgnored var onHotkeysChanged: (() -> Void)?

    // Feature modules — all first-class, same lifecycle contract (Core/Feature.swift).
    let shelf: ShelfStore
    let compression: CompressionService
    let actions: FileActionRunner
    let shake: ShakeToActController
    let music: NowPlayingService
    let calendar: CalendarService
    let mirror: MirrorService
    let apps: AppShortcutsStore
    let play: PlayEngine
    let menuBar: MenuBarHider
    let clipboard: ClipboardHistory
    let focus: FocusTimer
    let widgets: WidgetsHub
    let updates = UpdateChecker()

    /// Toasts shown under the notch ("Saved 12.4 MB").
    private(set) var toast: String?
    @ObservationIgnored private var toastTask: Task<Void, Never>?

    init() {
        shelf = ShelfStore()
        compression = CompressionService()
        actions = FileActionRunner(compression: compression)
        music = NowPlayingService()
        calendar = CalendarService()
        mirror = MirrorService()
        apps = AppShortcutsStore()
        play = PlayEngine()
        menuBar = MenuBarHider()
        clipboard = ClipboardHistory()
        focus = FocusTimer()
        widgets = WidgetsHub()
        shake = ShakeToActController()
        shake.env = self
        actions.env = self
        focus.env = self
        clipboard.env = self
    }

    private var allFeatures: [NotchFeature] {
        [shelf, compression, music, calendar, widgets, mirror, apps, play, menuBar, clipboard, focus]
    }

    func start() {
        pointer.start()
        clipboard.limit = settings.clipboardLimit
        widgets.configure(settings: settings)
        for f in allFeatures { f.start() }
        clipboard.setEnabled(settings.clipboardEnabled)
        shake.start()
        updates.onFound = { [weak self] r in self?.showToast("Goble Notch \(r.version) is available · Settings → General") }
        updates.start()
        // Displays asleep / screen locked: stop background checks entirely, resume on return.
        EnergyMonitor.shared.onAwayChange = { [weak self] away in
            guard let self else { return }
            self.clipboard.setEnabled(!away && self.settings.clipboardEnabled)
            if !away { self.music.resync() }
        }
    }

    func feature(for page: PageID) -> NotchFeature? {
        switch page {
        case .music: music
        case .today: calendar
        case .widgets: widgets
        case .shelf: shelf
        case .clipboard: clipboard
        case .mirror: mirror
        case .apps: apps
        case .play: play
        }
    }

    /// Ear priority: compression > music > focus timer > meeting < 15 min > shelf > idle (pet).
    var currentEar: EarState {
        let allowed = Set(settings.earSources)
        return allFeatures.compactMap(\.ear)
            .filter { ear in EarSource(ear.priority).map { allowed.contains($0) } ?? true }
            .max { $0.priority < $1.priority }
            ?? EarState(priority: .idle, left: .none, right: .none)
    }

    func notchDidChange(open: Bool) {
        play.notchDidChange(open: open)
    }

    // MARK: Drops into the notch (drag mode)

    func handleNotchDrop(urls: [URL], zone: NotchDropZone, modifiers: NSEvent.ModifierFlags) {
        let options = ActionOptions(modifiers: modifiers)
        switch zone {
        case .keep:
            shelf.add(urls)
        case .compress:
            actions.run(.compress, on: urls, options: options)
        case .convert:
            let action = FileActionCatalog.defaultConvert(for: urls)
            actions.run(action, on: urls, options: options)
        }
    }

    func showToast(_ text: String) {
        toastTask?.cancel()
        withNotchAnimation(.bud) { toast = text }
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.4))
            guard !Task.isCancelled else { return }
            withNotchAnimation(.bud) { self?.toast = nil }
        }
    }
}

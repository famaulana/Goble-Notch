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
    /// Set by AppDelegate: shows the Settings window.
    @ObservationIgnored var onOpenSettings: (() -> Void)?
    /// Set by AppDelegate: opens the notch on the Agents page (an agent is asking).
    @ObservationIgnored var onAgentNeedsYou: (() -> Void)?
    /// Settings section to jump to the next time Settings shows (e.g. "See Goble Pro").
    var requestedSettingsSection: SettingsView.Section?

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

    // Goble Pro (claude/pro-plan.md): new features only, nothing free moves behind it.
    let pro = ProStore()
    let lyrics = LyricsService()
    let agents: AgentHub
    let automations = AutomationCenter()
    let sync = SyncService()
    let notifications = NotificationMirror()

    /// Toasts shown under the notch ("Saved 12.4 MB").
    private(set) var toast: String?
    @ObservationIgnored private var toastTask: Task<Void, Never>?

    init() {
        shelf = ShelfStore()
        compression = CompressionService()
        actions = FileActionRunner(compression: compression)
        // Demo mode: a fake in-memory player instead of Apple Music / Spotify / media-control.
        music = DemoMode.isEnabled ? NowPlayingService(providers: [DemoMusicProvider()]) : NowPlayingService()
        calendar = CalendarService()
        mirror = MirrorService()
        apps = AppShortcutsStore()
        play = PlayEngine()
        menuBar = MenuBarHider()
        clipboard = ClipboardHistory()
        focus = FocusTimer()
        widgets = WidgetsHub()
        agents = AgentHub()
        shake = ShakeToActController()
        shake.env = self
        actions.env = self
        focus.env = self
        clipboard.env = self
        agents.env = self
        automations.env = self
        sync.env = self
        notifications.env = self
        settings.isPro = { [weak self] in self?.pro.isPro ?? false }
        settings.isSupporter = { [weak self] in self?.pro.isSupporter ?? false }
        if DemoMode.isEnabled { DemoData.apply(to: settings) }   // in memory: AppSettings doesn't save in demo mode
    }

    private var allFeatures: [NotchFeature] {
        [shelf, compression, music, calendar, widgets, mirror, apps, play, menuBar, clipboard, focus, agents, notifications]
    }

    /// Launch: only what the closed notch needs to draw and react to the pointer runs now
    /// (AppDelegate then builds the notch panels and the status item); feature start-up
    /// (EventKit, Notification Center probe, Agent server, automations, sync, app list)
    /// runs on the next main-queue turn so the notch appears first.
    func start() {
        pointer.start()
        clipboard.limit = settings.clipboardLimit
        widgets.configure(settings: settings)
        DispatchQueue.main.async { [weak self] in self?.startFeatures() }
    }

    private func startFeatures() {
        for f in allFeatures { f.start() }
        clipboard.setEnabled(settings.clipboardEnabled)
        shake.start()
        updates.onFound = { [weak self] r in self?.showToast("Goble Notch \(r.version) is available · Settings → General") }
        if !DemoMode.isEnabled { updates.start() }    // no "update available" toast mid-recording
        automations.reconcile()
        sync.reconcile()
        // ProStore.everythingFree: no trial notice and no licence renewal (the server is shut down).
        if !ProStore.everythingFree {
            if pro.consumeTrialEndedNotice() {
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(3))
                    self?.showToast("Your Pro trial ended. Everything free keeps working.")
                }
            }
            refreshProLicence(after: .seconds(8))
        }
        // Displays asleep / screen locked: stop background checks entirely, resume on return.
        EnergyMonitor.shared.onAwayChange = { [weak self] away in
            guard let self else { return }
            self.clipboard.setEnabled(!away && self.settings.clipboardEnabled)
            if !away { self.music.resync(); self.sync.resume(); self.proStatusChanged(); self.refreshProLicence(after: .seconds(5)) }
        }
        if DemoMode.isEnabled { DemoDirector.shared.start(env: self) }
    }

    func feature(for page: PageID) -> NotchFeature? {
        switch page {
        case .music: music
        case .today: calendar
        case .widgets: widgets
        case .shelf: shelf
        case .clipboard: clipboard
        case .agents: agents
        case .notifications: notifications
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

    /// Quiet licence renewal, well after launch so it never competes with the first frames.
    /// ProStore only goes online in a licence's last week, at most once a day.
    private func refreshProLicence(after delay: Duration) {
        guard !ProStore.everythingFree else { return }
        Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self else { return }
            if await self.pro.refreshIfNeeded() { self.proStatusChanged() }
        }
    }

    /// Pro turned on/off (trial started, key activated, trial over): start/stop Pro services.
    func proStatusChanged() {
        agents.reconcile()
        automations.reconcile()
        sync.reconcile()
    }

    func openSettings(_ section: SettingsView.Section? = nil) {
        if let section { requestedSettingsSection = section }
        onOpenSettings?()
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

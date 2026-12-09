import AppKit
import Foundation

/// Marketing demo mode: every page shows believable fake content (Core/DemoData.swift),
/// all of it in memory. Off unless the app is launched with
///
///     open -a "Goble Notch" --args -GobleDemo YES
///
/// Only the launch-argument domain is read, never the persistent defaults, so it can't be
/// left on by accident: quit and relaunch normally and it's gone.
///
/// While it's on, the services never write EventKit, Application Support notes, iCloud sync,
/// UserDefaults settings or the clipboard image cache; never poll NSPasteboard; never read
/// the Notification Center database; never start the Agent Island server or touch hooks.
enum DemoMode {
    static let argument = "GobleDemo"

    /// Decided once at launch.
    static let isEnabled: Bool = isEnabled(
        in: UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain))

    /// `-GobleDemo YES` / `true` / `1` (any case). Anything else, or no argument, is off.
    static func isEnabled(in argumentDomain: [String: Any]) -> Bool {
        switch argumentDomain[argument] {
        case let b as Bool: b
        case let n as NSNumber: n.boolValue
        case let s as String: ["yes", "true", "1"].contains(s.lowercased())
        default: false
        }
    }
}

/// Runs the on-camera moments in demo mode: the first notification card a few seconds after
/// launch, plus global trigger keys (⌃⌥⌘N next notification, ⌃⌥⌘A agent permission request).
@MainActor
final class DemoDirector {
    static let shared = DemoDirector()

    /// Shown in docs/launch/DEMO_RECORDING.md.
    static let nextNotificationKey = Hotkey(keyCode: 45, modifiers: NSEvent.ModifierFlags([.control, .option, .command]).rawValue, key: "N")
    static let agentAskKey = Hotkey(keyCode: 0, modifiers: NSEvent.ModifierFlags([.control, .option, .command]).rawValue, key: "A")

    private weak var env: AppEnvironment?
    private var hotkeys: [GlobalHotkey] = []
    private var notificationIndex = 0
    private var started = false
    private lazy var notifications: [MirroredNotification] = DemoData.notificationSequence()

    func start(env: AppEnvironment) {
        guard DemoMode.isEnabled, !started else { return }
        started = true
        self.env = env
        Log.feature.info("Demo mode ON: fake content loaded, real stores untouched")
        hotkeys = [
            GlobalHotkey(keyCode: Self.nextNotificationKey.keyCode, modifiers: Self.nextNotificationKey.flags) { [weak self] in
                self?.fireNextNotification()
            },
            GlobalHotkey(keyCode: Self.agentAskKey.keyCode, modifiers: Self.agentAskKey.flags) { [weak self] in
                self?.env?.agents.demoAsk()
            },
        ]
        // First card ~4 s after launch.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            self?.fireNextNotification()
        }
        // Keep the working Claude Code session's status line moving.
        Task { [weak self] in
            var step = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(7))
                guard let self, let env = self.env else { return }
                step += 1
                env.agents.demoAdvance(step: step)
            }
        }
    }

    func fireNextNotification() {
        guard let env, !notifications.isEmpty else { return }
        let n = notifications[notificationIndex % notifications.count]
        notificationIndex += 1
        env.notifications.demoDeliver(n)
    }
}

/// The fake player behind the Music page in demo mode: plays on launch, progress moves,
/// play/pause/next/previous/seek work, and it moves to the next track at the end.
@MainActor
final class DemoMusicProvider: NowPlayingProvider {
    let id = "demo.player"
    let displayName = "Apple Music"
    private var update: (@MainActor (NowPlaying?) -> Void)?
    private var index = 0
    private var position: TimeInterval = DemoData.startPosition
    private var positionDate = Date.now
    private var playing = true
    private var artwork: [Int: NSImage] = [:]
    private var endTask: Task<Void, Never>?

    private var track: DemoData.Track { DemoData.tracks[index % DemoData.tracks.count] }
    private var current: TimeInterval {
        playing ? min(track.duration, position + Date.now.timeIntervalSince(positionDate)) : position
    }

    func start(update: @escaping @MainActor (NowPlaying?) -> Void) {
        self.update = update
        positionDate = .now
        emit()
    }

    func resync() { emit() }

    func send(_ command: MediaCommand) {
        switch command {
        case .playPause:
            position = current
            positionDate = .now
            playing.toggle()
        case .next:
            index = (index + 1) % DemoData.tracks.count
            position = 0; positionDate = .now; playing = true
        case .previous:
            if current < 3 { index = (index + DemoData.tracks.count - 1) % DemoData.tracks.count }
            position = 0; positionDate = .now; playing = true
        }
        emit()
    }

    func seek(to seconds: TimeInterval) {
        position = max(0, min(track.duration, seconds))
        positionDate = .now
        emit()
    }

    func loadArtwork() async -> NSImage? { art(for: index) }

    private func art(for i: Int) -> NSImage {
        if let hit = artwork[i] { return hit }
        let image = DemoData.artwork(for: DemoData.tracks[i % DemoData.tracks.count])
        artwork[i] = image
        return image
    }

    private func emit() {
        let t = track
        update?(NowPlaying(title: t.title, artist: t.artist, album: t.album, duration: t.duration,
                           position: current, positionDate: .now, isPlaying: playing,
                           artwork: art(for: index), sourceID: id))
        position = current
        positionDate = .now
        endTask?.cancel()
        guard playing else { return }
        let remaining = t.duration - position
        endTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0.5, remaining)))
            guard !Task.isCancelled else { return }
            self?.send(.next)
        }
    }
}

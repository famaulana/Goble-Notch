import AppKit
import Observation

struct NowPlaying: Equatable {
    var title: String
    var artist: String
    var album: String
    var duration: TimeInterval
    /// Position at `positionDate`; current position is extrapolated while playing (no polling).
    var position: TimeInterval
    var positionDate: Date
    var isPlaying: Bool
    var artwork: NSImage?
    /// Bundle ID of the player app (also the provider's id).
    var sourceID: String

    func currentPosition(at date: Date = .now) -> TimeInterval {
        guard isPlaying else { return position }
        return min(duration, position + date.timeIntervalSince(positionDate))
    }
}

enum MediaCommand { case playPause, next, previous }

/// One player integration. This is the seam for the planned **plugin system**
/// (docs/IMPLEMENTATION_PLAN.md → Plugins): Apple Music ships built in; every other
/// player (Spotify, browsers, VLC…) becomes a downloadable plugin that provides one of these.
@MainActor
protocol NowPlayingProvider: AnyObject {
    var id: String { get }              // player bundle ID
    var displayName: String { get }
    /// Begin listening; call `update` on every change (nil = stopped). Event-driven only.
    func start(update: @escaping @MainActor (NowPlaying?) -> Void)
    func send(_ command: MediaCommand)
    func seek(to seconds: TimeInterval)
    func loadArtwork() async -> NSImage?
    /// Re-read the current state now (launch, wake, page shown). Event-only players never
    /// announce what was ALREADY playing, so without this music started before Goble Notch
    /// would stay invisible until the next track change.
    func resync()
}

extension NowPlayingProvider {
    func resync() {}
}

/// Aggregates providers; the most recently changed playing source wins.
@Observable
@MainActor
final class NowPlayingService: NotchFeature {
    private(set) var nowPlaying: NowPlaying?
    @ObservationIgnored private(set) var providers: [NowPlayingProvider] = []

    var page: PageID? { .music }

    var ear: EarState? {
        guard let np = nowPlaying, np.isPlaying else { return nil }
        return EarState(priority: .music,
                        left: np.artwork.map(EarGlyph.image) ?? .symbol("music.note"),
                        right: .waveform(playing: true))
    }

    init() {
        self.providers = Self.builtInProviders()
    }

    init(providers: [NowPlayingProvider]) {
        self.providers = providers
    }

    /// Built in: Apple Music (default). Spotify is bundled for now. If the Homebrew
    /// `media-control` tool is installed, System Now Playing adds YouTube Music, browsers
    /// and every other player (first "brew plugin").
    static func builtInProviders() -> [NowPlayingProvider] {
        let dedicated: [NowPlayingProvider] = [AppleMusicProvider(), SpotifyProvider()]
        let system = SystemNowPlayingProvider(ignoring: Set(dedicated.map(\.id)))
        return dedicated + (system.map { [$0] } ?? [])
    }

    /// True when System Now Playing (media-control) is active.
    var hasSystemSource: Bool { providers.contains { $0.id == "system.nowplaying" } }

    /// Plugins call this when installed/enabled.
    func register(_ provider: NowPlayingProvider) {
        guard !providers.contains(where: { $0.id == provider.id }) else { return }
        providers.append(provider)
        provider.start { [weak self] np in self?.apply(np, from: provider) }
    }

    func start() {
        for p in providers { p.start { [weak self, unowned p] np in self?.apply(np, from: p) } }
        resync()
        // After sleep the players may have changed state without us hearing about it.
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.resync() }
        }
    }

    @ObservationIgnored private var wakeObserver: NSObjectProtocol?

    func resync() { for p in providers { p.resync() } }

    /// Opening the Music page with nothing showing: look again rather than show an empty page.
    func pageWillAppear() { if nowPlaying == nil { resync() } }

    private func apply(_ incoming: NowPlaying?, from provider: NowPlayingProvider) {
        // Players (media-control especially) repeat the same state often. Skip updates that
        // change nothing visible, so the ears and Music page don't re-render for nothing.
        if let np = incoming, let cur = nowPlaying, np.sourceID == cur.sourceID, np.title == cur.title,
           np.artist == cur.artist, np.isPlaying == cur.isPlaying, abs(np.duration - cur.duration) < 1,
           abs(np.currentPosition() - cur.currentPosition()) < 2,
           np.artwork == nil || cur.artwork != nil {
            return
        }
        guard var np = incoming else {
            if nowPlaying?.sourceID == provider.id { withNotchAnimation { nowPlaying = nil } }
            return
        }
        // A paused source never steals the slot from another one that's playing.
        if let current = nowPlaying, current.sourceID != np.sourceID, current.isPlaying, !np.isPlaying { return }
        let sameTrack = nowPlaying?.sourceID == np.sourceID && nowPlaying?.title == np.title
        // Artwork can arrive in the event itself (System Now Playing) or a moment later.
        // Keep what we have, take a new one whenever it shows up, never drop to nil mid-track.
        if let incoming = np.artwork {
            np.artwork = incoming.downsampled(to: 160)
        } else if sameTrack {
            np.artwork = nowPlaying?.artwork
        }
        withNotchAnimation(.notchQuick) { nowPlaying = np }
        if np.artwork == nil && (!sameTrack || artworkTask == nil) {
            fetchArtwork(from: provider, title: np.title)
        }
    }

    @ObservationIgnored private var artworkTask: Task<Void, Never>?

    /// Ask the provider for artwork, retrying while it's still missing (browsers often
    /// publish the cover a second or two after the title).
    private func fetchArtwork(from provider: NowPlayingProvider, title: String) {
        artworkTask?.cancel()
        artworkTask = Task { [weak self] in
            for delay in [0.0, 1.0, 2.5, 5.0] {
                if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
                guard !Task.isCancelled, let self, self.nowPlaying?.title == title else { return }
                if self.nowPlaying?.artwork != nil { break }
                if let art = await provider.loadArtwork() {
                    guard self.nowPlaying?.title == title else { return }
                    withNotchAnimation(.notchQuick) { self.nowPlaying?.artwork = art.downsampled(to: 160) }
                    break
                }
            }
            self?.artworkTask = nil
        }
    }

    private var activeProvider: NowPlayingProvider? {
        providers.first { $0.id == nowPlaying?.sourceID }
    }

    func playPause() { activeProvider?.send(.playPause) }
    func next() { activeProvider?.send(.next) }
    func previous() { activeProvider?.send(.previous) }

    func seek(to seconds: TimeInterval) {
        activeProvider?.seek(to: seconds)
        nowPlaying?.position = seconds
        nowPlaying?.positionDate = .now
    }
}

// MARK: - Distributed-notification players (Apple Music, Spotify)

/// Players that post a distributed notification on every state change and accept
/// AppleScript commands. Zero polling.
@MainActor
class ScriptablePlayerProvider: NowPlayingProvider {
    let id: String
    let displayName: String
    private let notification: String
    private var observer: NSObjectProtocol?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var last: NowPlaying?
    private var update: (@MainActor (NowPlaying?) -> Void)?

    /// AppleScript that returns {name, artist, album, duration, position, state as text}
    /// for the current track, or {} when stopped. Guarded by `is running` so it never
    /// launches the player.
    var snapshotScript: String? { nil }
    /// Spotify reports duration in milliseconds, Music in seconds.
    var durationInMilliseconds: Bool { false }

    init(id: String, displayName: String, notification: String) {
        self.id = id
        self.displayName = displayName
        self.notification = notification
    }

    func start(update: @escaping @MainActor (NowPlaying?) -> Void) {
        self.update = update
        let ws = NSWorkspace.shared.notificationCenter
        let playerID = id
        let mine: @Sendable (Notification) -> Bool = { n in
            (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier == playerID
        }
        workspaceObservers = [
            // Player opened after Goble Notch: read its state once it has loaded.
            ws.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] n in
                guard mine(n) else { return }
                MainActor.assumeIsolated {
                    Task { [weak self] in try? await Task.sleep(for: .seconds(2)); self?.resync() }
                }
            },
            // Player quit: clear it immediately (Music/Spotify don't always post "Stopped").
            ws.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] n in
                guard mine(n) else { return }
                MainActor.assumeIsolated { self?.last = nil; self?.update?(nil) }
            },
        ]
        observer = DistributedNotificationCenter.default().addObserver(
            forName: .init(notification), object: nil, queue: .main
        ) { [weak self] n in
            let info = n.userInfo ?? [:]
            MainActor.assumeIsolated {
                guard let self else { return }
                let np = self.parse(info)
                self.last = np
                update(np)
            }
        }
    }

    private func parse(_ info: [AnyHashable: Any]) -> NowPlaying? {
        let state = info["Player State"] as? String ?? ""
        guard state != "Stopped" else { return nil }
        let durationMs = (info["Total Time"] as? Double) ?? (info["Duration"] as? Double) ?? 0
        var position = (info["Player Position"] as? Double) ?? (info["Playback Position"] as? Double) ?? 0
        let title = info["Name"] as? String ?? ""
        // Some events omit position on pause/resume: keep extrapolating from the last one.
        if position == 0, let old = last, old.title == title { position = old.currentPosition() }
        return NowPlaying(title: title, artist: info["Artist"] as? String ?? "",
                          album: info["Album"] as? String ?? "", duration: durationMs / 1000,
                          position: position, positionDate: .now, isPlaying: state == "Playing",
                          artwork: nil, sourceID: id)
    }

    func send(_ command: MediaCommand) {
        let verb = switch command {
        case .playPause: "playpause"
        case .next: "next track"
        case .previous: "previous track"
        }
        Self.run("tell application id \"\(id)\" to \(verb)")
    }

    func seek(to seconds: TimeInterval) {
        Self.run("tell application id \"\(id)\" to set player position to \(seconds)")
    }

    func loadArtwork() async -> NSImage? { nil }

    private struct Snapshot: Sendable {
        var title = "", artist = "", album = "", state = ""
        var duration = 0.0, position = 0.0
    }

    func resync() {
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty else { return }
        guard let script = snapshotScript else { return }
        let ms = durationInMilliseconds
        Task { [weak self] in
            let snap: Snapshot? = await Task.detached(priority: .utility) {
                guard let d = Self.runSync(script), d.numberOfItems >= 6 else { return nil }
                return Snapshot(title: d.atIndex(1)?.stringValue ?? "", artist: d.atIndex(2)?.stringValue ?? "",
                                album: d.atIndex(3)?.stringValue ?? "", state: d.atIndex(6)?.stringValue ?? "",
                                duration: d.atIndex(4)?.doubleValue ?? 0, position: d.atIndex(5)?.doubleValue ?? 0)
            }.value
            guard let self, let snap, !snap.title.isEmpty else { return }
            let np = NowPlaying(title: snap.title, artist: snap.artist, album: snap.album,
                                duration: ms ? snap.duration / 1000 : snap.duration,
                                position: snap.position, positionDate: .now,
                                isPlaying: snap.state.lowercased().contains("playing"),
                                artwork: nil, sourceID: self.id)
            self.last = np
            self.update?(np)
        }
    }

    static func run(_ source: String) {
        Task.detached(priority: .userInitiated) { _ = runSync(source) }
    }

    static func snapshot(for bundleID: String) -> String {
        """
        if application id "\(bundleID)" is running then
            tell application id "\(bundleID)"
                if player state is stopped then return {}
                set t to current track
                return {name of t, artist of t, album of t, duration of t, player position, player state as text}
            end tell
        end if
        return {}
        """
    }

    nonisolated static func runSync(_ source: String) -> NSAppleEventDescriptor? {
        var error: NSDictionary?
        return NSAppleScript(source: source)?.executeAndReturnError(&error)
    }
}

/// Built-in default.
final class AppleMusicProvider: ScriptablePlayerProvider {
    init() { super.init(id: "com.apple.Music", displayName: "Apple Music", notification: "com.apple.Music.playerInfo") }

    override var snapshotScript: String? { Self.snapshot(for: "com.apple.Music") }

    override func loadArtwork() async -> NSImage? {
        await Task.detached(priority: .utility) {
            Self.runSync("tell application id \"com.apple.Music\" to get raw data of artwork 1 of current track")?.data
        }.value.flatMap(NSImage.init(data:))
    }
}

/// Bundled for now → first candidate to move into a plugin.
final class SpotifyProvider: ScriptablePlayerProvider {
    init() { super.init(id: "com.spotify.client", displayName: "Spotify", notification: "com.spotify.client.PlaybackStateChanged") }

    override var snapshotScript: String? { Self.snapshot(for: "com.spotify.client") }
    override var durationInMilliseconds: Bool { true }

    override func loadArtwork() async -> NSImage? {
        let urlString = await Task.detached(priority: .utility) {
            Self.runSync("tell application id \"com.spotify.client\" to get artwork url of current track")?.stringValue
        }.value
        guard let s = urlString, let url = URL(string: s),
              let (data, _) = try? await URLSession.shared.data(from: url) else { return nil }
        return NSImage(data: data)
    }
}

extension NSImage {
    /// Small copy for ears and the Music page; keeps memory low.
    /// One side × side pt bitmap at 2× (what lockFocus produced on Retina), drawn with
    /// CoreGraphics instead of lockFocus (deprecated, main-thread-bound, screen-dependent).
    func downsampled(to side: CGFloat) -> NSImage {
        let target = NSSize(width: side, height: side)
        let px = Int(side * 2)
        var proposed = CGRect(x: 0, y: 0, width: px, height: px)   // picks the best rep for 2×
        guard let cg = cgImage(forProposedRect: &proposed, context: nil, hints: nil),
              let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            let out = NSImage(size: target)          // fallback: the previous implementation
            out.lockFocus()
            draw(in: NSRect(origin: .zero, size: target), from: .zero, operation: .copy, fraction: 1)
            out.unlockFocus()
            return out
        }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: px, height: px))
        guard let small = ctx.makeImage() else { return self }
        return NSImage(cgImage: small, size: target)
    }
}

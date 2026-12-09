import Foundation
import Observation

/// Sync your Macs (Goble Pro). One small JSON file in iCloud Drive:
///   ~/Library/Mobile Documents/com~apple~CloudDocs/Goble Notch/sync.json
/// No accounts, no server, no extra entitlements: iCloud Drive moves the file, every Mac
/// with Goble Notch and Sync on applies the newest copy. Watch folders stay per-Mac
/// (paths differ between machines).
@Observable
@MainActor
final class SyncService {
    weak var env: AppEnvironment?
    private(set) var lastSync: Date?
    private(set) var status = ""

    @ObservationIgnored private var source: DispatchSourceFileSystemObject?
    @ObservationIgnored private var pushTask: Task<Void, Never>?
    /// Changes made by applying another Mac's copy must not be pushed straight back.
    @ObservationIgnored private var ignoreChangesUntil = Date.distantPast
    @ObservationIgnored private var observing = false

    static var folder: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/Goble Notch", isDirectory: true)
    }
    static var file: URL { folder.appendingPathComponent("sync.json") }
    static var iCloudDriveAvailable: Bool {
        FileManager.default.fileExists(atPath: folder.deletingLastPathComponent().path)
    }

    private var active: Bool {
        guard !DemoMode.isEnabled, let env else { return false }   // demo mode never touches iCloud Drive
        return env.settings.syncEnabled && env.pro.has(.sync) && Self.iCloudDriveAvailable
    }

    /// Start/stop to match Settings + Pro.
    func reconcile() {
        source?.cancel()
        source = nil
        guard active else {
            status = Self.iCloudDriveAvailable ? "" : "iCloud Drive is off on this Mac."
            return
        }
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        pull()
        watchFolder()
        if !observing { observing = true; observeSettings() }
        schedulePush()
    }

    /// Call when the Mac wakes: iCloud may have brought a newer file while asleep.
    func resume() { if active { pull() } }

    // MARK: Snapshot

    private struct Snapshot: Codable {
        var version = 1
        var device: String
        var updated: Date
        var petSpecies: String
        var petColor: String
        var petHat: String
        var petSkin: String
        var glassTheme: String
        var glassTint: Double
        var motionLevel: String
        var enabledPages: [String]
        var widgetCards: [String]
        var compressionLevel: String
        var disabledShakeActions: [String]
        var shakeSensitivity: Double
        var presets: [CompressionPreset]
        var showLyrics: Bool
    }

    private func snapshot() -> Snapshot? {
        guard let s = env?.settings else { return nil }
        return Snapshot(device: DeviceID.current, updated: .now, petSpecies: s.petSpecies.rawValue, petColor: s.petColorHex,
                        petHat: s.petHat.rawValue, petSkin: s.petSkin.rawValue, glassTheme: s.glassTheme.rawValue,
                        glassTint: s.glassTint, motionLevel: s.motionLevel.rawValue,
                        enabledPages: s.enabledPages.map(\.rawValue), widgetCards: s.widgetCards.map(\.rawValue),
                        compressionLevel: s.compressionLevel.rawValue, disabledShakeActions: s.disabledShakeActions,
                        shakeSensitivity: s.shakeSensitivity, presets: s.presets, showLyrics: s.showLyrics)
    }

    private func apply(_ snap: Snapshot) {
        guard let s = env?.settings else { return }
        ignoreChangesUntil = .now.addingTimeInterval(1)
        if let v = PetSpecies(rawValue: snap.petSpecies), v != s.petSpecies { s.petSpecies = v }
        if snap.petColor != s.petColorHex { s.petColorHex = snap.petColor }
        if let v = PetHat(rawValue: snap.petHat), v != s.petHat { s.petHat = v }
        if let v = PetSkin(rawValue: snap.petSkin), v != s.petSkin { s.petSkin = v }
        if let v = GlassTheme(rawValue: snap.glassTheme), v != s.glassTheme { s.glassTheme = v }
        if snap.glassTint != s.glassTint { s.glassTint = snap.glassTint }
        if let v = MotionLevel(rawValue: snap.motionLevel), v != s.motionLevel { s.motionLevel = v }
        let pages = snap.enabledPages.compactMap(PageID.init(rawValue:))
        if !pages.isEmpty, pages != s.enabledPages { s.enabledPages = pages }
        let cards = snap.widgetCards.compactMap(WidgetCard.init(rawValue:))
        if cards != s.widgetCards { s.widgetCards = cards }
        if let v = CompressionLevel(rawValue: snap.compressionLevel), v != s.compressionLevel { s.compressionLevel = v }
        if snap.disabledShakeActions != s.disabledShakeActions { s.disabledShakeActions = snap.disabledShakeActions }
        if snap.shakeSensitivity != s.shakeSensitivity { s.shakeSensitivity = snap.shakeSensitivity }
        if snap.presets != s.presets { s.presets = snap.presets }
        if snap.showLyrics != s.showLyrics { s.showLyrics = snap.showLyrics }
    }

    // MARK: Push / pull

    /// Re-arms itself after every change to a synced setting (Observation, no polling).
    private func observeSettings() {
        withObservationTracking {
            _ = snapshot()
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                if Date.now > self.ignoreChangesUntil { self.schedulePush() }
                self.observeSettings()
            }
        }
    }

    private func schedulePush() {
        guard active else { return }
        pushTask?.cancel()
        pushTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.push()
        }
    }

    private func push() {
        guard active, var snap = snapshot() else { return }
        snap.updated = .now
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try encoder.encode(snap).write(to: Self.file, options: .atomic)
            lastSync = snap.updated
            UserDefaults.standard.set(snap.updated, forKey: "sync.lastApplied")
            status = ""
        } catch {
            status = "Couldn't write to iCloud Drive: \(error.localizedDescription)"
        }
    }

    private func pull() {
        guard let data = try? Data(contentsOf: Self.file) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let snap = try? decoder.decode(Snapshot.self, from: data) else { return }
        let last = UserDefaults.standard.object(forKey: "sync.lastApplied") as? Date ?? .distantPast
        guard snap.device != DeviceID.current, snap.updated > last else { return }
        apply(snap)
        UserDefaults.standard.set(snap.updated, forKey: "sync.lastApplied")
        lastSync = snap.updated
    }

    /// iCloud Drive replaces the file when another Mac's copy arrives: watch the folder.
    private func watchFolder() {
        let fd = open(Self.folder.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename], queue: .main)
        src.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.pull() }
        }
        src.setCancelHandler { close(fd) }
        src.resume()
        source = src
    }
}

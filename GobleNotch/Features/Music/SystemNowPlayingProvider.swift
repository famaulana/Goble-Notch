import AppKit
import ImageIO

/// Reads macOS's own "Now Playing" (what Control Center shows) through the open-source
/// `media-control` CLI (BSD-3-Clause, `brew install media-control`). This covers YouTube Music
/// and anything else in a browser, plus Podcasts, VLC… macOS 15.4+ blocks apps from reading
/// MediaRemote directly; media-control works around that via the system Perl.
///
/// First "brew plugin" (see docs/IMPLEMENTATION_PLAN.md → Plugins): Goble Notch uses it only
/// when the binary is installed. Event-driven: one long-lived `media-control stream`
/// process, one JSON object per line; no polling.
@MainActor
final class SystemNowPlayingProvider: NowPlayingProvider {
    let id = "system.nowplaying"
    let displayName = "System Now Playing"

    /// Players that already have a dedicated provider: skip them here to avoid duplicates.
    private let ignoredBundleIDs: Set<String>
    private let binary: URL
    private var process: Process?
    private var update: (@MainActor (NowPlaying?) -> Void)?
    private var buffer = Data()
    private var lastArtwork: NSImage?
    private var lastArtworkKey = ""
    private var restarts = 0

    /// Homebrew locations (GUI apps don't inherit the shell PATH).
    static func findBinary() -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = ["/opt/homebrew/bin/media-control", "/usr/local/bin/media-control",
                          "\(home)/.homebrew/bin/media-control", "\(home)/homebrew/bin/media-control"]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }.map(URL.init(fileURLWithPath:))
    }

    init?(ignoring: Set<String>) {
        guard let bin = Self.findBinary() else { return nil }
        binary = bin
        ignoredBundleIDs = ignoring
    }

    func start(update: @escaping @MainActor (NowPlaying?) -> Void) {
        self.update = update
        launchStream()
    }

    private func launchStream() {
        let p = Process()
        p.executableURL = binary
        p.arguments = ["stream", "--no-diff"]   // full payload on every line
        let out = Pipe()
        p.standardOutput = out
        p.standardError = Pipe()
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let chunk = h.availableData
            guard !chunk.isEmpty else { return }
            Task { @MainActor in self?.consume(chunk) }
        }
        p.terminationHandler = { [weak self] _ in
            Task { @MainActor in self?.restartLater() }
        }
        do {
            try p.run()
            process = p
            Log.feature.info("Now Playing: media-control stream started (\(self.binary.path, privacy: .public))")
        } catch {
            Log.feature.error("Now Playing: failed to start media-control: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Never gives up for good (that's how "music stopped being detected" happens):
    /// back off 2, 4, 8… up to 60 s between attempts, and restart right away on wake.
    private func restartLater() {
        restarts += 1
        let wait = min(60.0, pow(2.0, Double(min(restarts, 6))))
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard let self, self.process?.isRunning != true else { return }
            self.launchStream()
        }
    }

    func resync() {
        if process?.isRunning != true { restarts = 0; launchStream() }
    }

    private func consume(_ chunk: Data) {
        buffer.append(chunk)
        while let nl = buffer.firstIndex(of: 0x0A) {
            let line = buffer[buffer.startIndex..<nl]
            buffer.removeSubrange(buffer.startIndex...nl)
            guard !line.isEmpty,
                  let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
            restarts = 0
            let payload = (obj["payload"] as? [String: Any]) ?? obj
            update?(parse(payload))
        }
    }

    // MARK: Parsing (tolerant: field names differ slightly between versions)

    private func parse(_ p: [String: Any]) -> NowPlaying? {
        let bundle = p["bundleIdentifier"] as? String ?? p["parentApplicationBundleIdentifier"] as? String ?? ""
        guard let title = p["title"] as? String, !title.isEmpty, !ignoredBundleIDs.contains(bundle) else { return nil }

        let duration = Self.number(p, "duration", "durationMicros", scaleMicros: "durationMicros") ?? 0
        var elapsed = Self.number(p, "elapsedTime", "elapsedTimeMicros", scaleMicros: "elapsedTimeMicros") ?? 0
        let playing = (p["playing"] as? Bool) ?? ((p["playbackRate"] as? Double).map { $0 > 0 } ?? false)
        // `elapsedTime` is measured at `timestamp`; bring it to "now" so our extrapolation is right.
        if playing, let ts = Self.date(p["timestamp"]) {
            elapsed += max(0, Date.now.timeIntervalSince(ts)) * ((p["playbackRate"] as? Double) ?? 1)
        }

        if let b64 = p["artworkData"] as? String {
            let key = "\(title)|\(b64.utf8.count)"     // base64 is ASCII: same value, O(1)
            if key != lastArtworkKey, let data = Data(base64Encoded: b64, options: .ignoreUnknownCharacters) {
                // Decode straight to a small thumbnail; the full-size cover is never kept.
                lastArtwork = Self.artworkThumbnail(data)
                lastArtworkKey = key
            }
        } else if !lastArtworkKey.hasPrefix(title + "|") {
            lastArtwork = nil
        }

        return NowPlaying(title: title, artist: p["artist"] as? String ?? "",
                          album: p["album"] as? String ?? "", duration: duration,
                          position: min(elapsed, duration > 0 ? duration : elapsed), positionDate: .now,
                          isPlaying: playing, artwork: lastArtwork, sourceID: id)
    }

    /// 320 px max (160 pt @2x, the largest the artwork is ever shown), via ImageIO.
    private static func artworkThumbnail(_ data: Data) -> NSImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let opts = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 320] as CFDictionary
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: CGFloat(cg.width) / 2, height: CGFloat(cg.height) / 2))
    }

    private static func number(_ p: [String: Any], _ key: String, _ microKey: String, scaleMicros: String) -> Double? {
        if let v = p[key] as? Double { return v }
        if let v = p[key] as? Int { return Double(v) }
        if let v = p[microKey] as? Double { return v / 1_000_000 }
        if let v = p[microKey] as? Int { return Double(v) / 1_000_000 }
        return nil
    }

    private static func date(_ any: Any?) -> Date? {
        if let s = any as? String {
            let f = ISO8601DateFormatter()
            f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return f.date(from: s) ?? ISO8601DateFormatter().date(from: s)
        }
        if let d = any as? Double { return d > 1e11 ? Date(timeIntervalSince1970: d / 1000) : Date(timeIntervalSince1970: d) }
        return nil
    }

    // MARK: Controls

    func send(_ command: MediaCommand) {
        switch command {
        case .playPause: run(["toggle-play-pause"])
        case .next: run(["next-track"])
        case .previous: run(["previous-track"])
        }
    }

    func seek(to seconds: TimeInterval) { run(["seek", String(format: "%.1f", seconds)]) }

    func loadArtwork() async -> NSImage? { lastArtwork }

    private func run(_ args: [String]) {
        let bin = binary
        Task.detached(priority: .userInitiated) {
            let p = Process()
            p.executableURL = bin
            p.arguments = args
            p.standardOutput = Pipe()
            p.standardError = Pipe()
            try? p.run()
            p.waitUntilExit()
            if p.terminationStatus != 0 {
                Log.feature.error("Now Playing: media-control \(args.joined(separator: " "), privacy: .public) exited \(p.terminationStatus)")
            }
        }
    }

    func stop() {
        process?.terminationHandler = nil
        process?.terminate()
        process = nil
    }
}

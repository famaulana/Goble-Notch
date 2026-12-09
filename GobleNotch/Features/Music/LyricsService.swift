import CryptoKit
import Foundation
import Observation

struct LyricLine: Codable, Equatable, Sendable {
    let time: TimeInterval
    let text: String
}

enum Lyrics: Equatable, Sendable {
    case loading
    case synced([LyricLine])
    case plain(String)
    case instrumental
    case notFound
}

/// Synced lyrics from LRCLIB (lrclib.net): free, open, no account or API key.
/// Fetched only while the Music page shows lyrics; cached on disk so a song is fetched once.
@Observable
@MainActor
final class LyricsService {
    private(set) var lyrics: Lyrics = .notFound
    @ObservationIgnored private var currentKey: String?
    @ObservationIgnored private var task: Task<Void, Never>?
    /// Small in-memory LRU over the disk cache (which stays unbounded as before).
    @ObservationIgnored private var memory: [String: Lyrics] = [:]
    @ObservationIgnored private var memoryOrder: [String] = []
    static let memoryLimit = 20

    func load(for np: NowPlaying?) {
        guard let np, !np.title.isEmpty else {
            currentKey = nil
            lyrics = .notFound
            return
        }
        let key = "\(np.artist.lowercased())|\(np.title.lowercased())"
        guard key != currentKey else { return }
        currentKey = key
        task?.cancel()
        // Demo mode: invented lyrics from DemoData. No network, no disk cache.
        if DemoMode.isEnabled { lyrics = DemoData.lyrics(for: np.title); return }
        if let hit = memory[key] ?? Self.readCache(key) {
            remember(key, hit)
            lyrics = hit
            return
        }
        lyrics = .loading
        let (artist, title, album, duration) = (np.artist, np.title, np.album, np.duration)
        task = Task { [weak self] in
            let result = await Self.fetch(artist: artist, title: title, album: album, duration: duration)
            guard !Task.isCancelled, let self, self.currentKey == key else { return }
            self.remember(key, result)
            self.lyrics = result
            Self.writeCache(key, result)
        }
    }

    private func remember(_ key: String, _ value: Lyrics) {
        memory[key] = value
        memoryOrder.removeAll { $0 == key }
        memoryOrder.append(key)
        while memoryOrder.count > Self.memoryLimit { memory[memoryOrder.removeFirst()] = nil }
    }

    /// Index of the line being sung at `position` (nil before the first line).
    nonisolated static func index(in lines: [LyricLine], at position: TimeInterval) -> Int? {
        var lo = 0, hi = lines.count - 1, found: Int?
        while lo <= hi {
            let mid = (lo + hi) / 2
            if lines[mid].time <= position { found = mid; lo = mid + 1 } else { hi = mid - 1 }
        }
        return found
    }

    // MARK: LRCLIB

    nonisolated private static let userAgent = "GobleNotch (https://github.com/famaulana/Goble-Notch)"

    nonisolated private static func fetch(artist: String, title: String, album: String,
                                          duration: TimeInterval) async -> Lyrics {
        var get = URLComponents(string: "https://lrclib.net/api/get")!
        get.queryItems = [URLQueryItem(name: "artist_name", value: artist), URLQueryItem(name: "track_name", value: title)]
        if !album.isEmpty { get.queryItems?.append(URLQueryItem(name: "album_name", value: album)) }
        if duration > 0 { get.queryItems?.append(URLQueryItem(name: "duration", value: String(Int(duration.rounded())))) }
        if let record = await request(get.url!) as? [String: Any], let parsed = parse(record) { return parsed }

        // Exact match failed (different album name, live version…): search, prefer synced.
        var search = URLComponents(string: "https://lrclib.net/api/search")!
        search.queryItems = [URLQueryItem(name: "artist_name", value: artist), URLQueryItem(name: "track_name", value: title)]
        guard let list = await request(search.url!) as? [[String: Any]], !list.isEmpty else { return .notFound }
        let best = list.first { ($0["syncedLyrics"] as? String)?.isEmpty == false } ?? list[0]
        return parse(best) ?? .notFound
    }

    nonisolated private static func request(_ url: URL) async -> Any? {
        var req = URLRequest(url: url)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 10
        guard let reply = try? await URLSession.shared.data(for: req),
              (reply.1 as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONSerialization.jsonObject(with: reply.0)
    }

    nonisolated private static func parse(_ record: [String: Any]) -> Lyrics? {
        if record["instrumental"] as? Bool == true { return .instrumental }
        if let lrc = record["syncedLyrics"] as? String {
            let lines = parseLRC(lrc)
            if !lines.isEmpty { return .synced(lines) }
        }
        if let plain = record["plainLyrics"] as? String, !plain.isEmpty { return .plain(plain) }
        return nil
    }

    /// "[01:23.45] text" lines; several timestamps on one line are allowed.
    nonisolated static func parseLRC(_ text: String) -> [LyricLine] {
        var out: [LyricLine] = []
        for raw in text.components(separatedBy: .newlines) {
            var rest = Substring(raw)
            var times: [TimeInterval] = []
            while rest.hasPrefix("["), let close = rest.firstIndex(of: "]") {
                let stamp = rest[rest.index(after: rest.startIndex)..<close]
                let parts = stamp.split(separator: ":")
                if parts.count == 2, let m = Double(parts[0]), let s = Double(parts[1]) { times.append(m * 60 + s) }
                rest = rest[rest.index(after: close)...]
            }
            let line = rest.trimmingCharacters(in: .whitespaces)
            for t in times { out.append(LyricLine(time: t, text: line)) }
        }
        return out.sorted { $0.time < $1.time }
    }

    // MARK: Disk cache (~/Library/Caches/app.goble.GobleNotch/lyrics)

    private struct Cached: Codable {
        var synced: [LyricLine]?
        var plain: String?
        var instrumental: Bool
    }

    private static var cacheDir: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("app.goble.GobleNotch/lyrics", isDirectory: true)
    }

    private static func cacheURL(_ key: String) -> URL {
        let name = SHA256.hash(data: Data(key.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        return cacheDir.appendingPathComponent(name + ".json")
    }

    private static func readCache(_ key: String) -> Lyrics? {
        guard let data = try? Data(contentsOf: cacheURL(key)),
              let c = try? JSONDecoder().decode(Cached.self, from: data) else { return nil }
        if c.instrumental { return .instrumental }
        if let s = c.synced { return .synced(s) }
        if let p = c.plain { return .plain(p) }
        return .notFound
    }

    private static func writeCache(_ key: String, _ lyrics: Lyrics) {
        let c: Cached
        switch lyrics {
        case .synced(let s): c = Cached(synced: s, instrumental: false)
        case .plain(let p): c = Cached(plain: p, instrumental: false)
        case .instrumental: c = Cached(instrumental: true)
        case .notFound, .loading: return      // might be a network hiccup: ask again next time
        }
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        try? JSONEncoder().encode(c).write(to: cacheURL(key))
    }
}

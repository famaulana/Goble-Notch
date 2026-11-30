import AppKit
import Observation

/// Checks GitHub Releases for a newer Goble Notch: once shortly after launch, then once a day.
/// One small HTTPS request, no data about you is sent, no third-party framework.
/// The repository comes from Info.plist → GobleRepository ("owner/repo").
@Observable
@MainActor
final class UpdateChecker {
    struct Release: Equatable { let version: String; let page: URL; let notes: String }

    private(set) var available: Release?
    private(set) var lastChecked: Date?
    private(set) var checking = false
    var automatic: Bool = UserDefaults.standard.object(forKey: "updates.automatic") as? Bool ?? true {
        didSet { UserDefaults.standard.set(automatic, forKey: "updates.automatic"); schedule() }
    }

    @ObservationIgnored var onFound: ((Release) -> Void)?
    @ObservationIgnored private var loop: Task<Void, Never>?

    static let repository: String? = {
        let r = Bundle.main.object(forInfoDictionaryKey: "GobleRepository") as? String ?? ""
        return r.contains("/") ? r : nil
    }()
    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }
    var releasesPage: URL? { Self.repository.flatMap { URL(string: "https://github.com/\($0)/releases") } }

    func start() { schedule() }

    private func schedule() {
        loop?.cancel()
        guard automatic, Self.repository != nil else { return }
        loop = Task { [weak self] in
            try? await Task.sleep(for: .seconds(30))           // stay out of the way at login
            while !Task.isCancelled {
                await self?.check(userInitiated: false)
                try? await Task.sleep(for: .seconds(24 * 3600))
            }
        }
    }

    func check(userInitiated: Bool) async {
        guard let repo = Self.repository, !checking else { return }
        checking = true
        defer { checking = false; lastChecked = .now }
        var req = URLRequest(url: URL(string: "https://api.github.com/repos/\(repo)/releases/latest")!)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("GobleNotch/\(Self.currentVersion)", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 15
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = json["tag_name"] as? String,
              let page = (json["html_url"] as? String).flatMap(URL.init(string:)) else {
            Log.feature.info("Update check failed or no releases yet")
            return
        }
        let version = tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
        guard Self.isNewer(version, than: Self.currentVersion) else { available = nil; return }
        let release = Release(version: version, page: page, notes: json["body"] as? String ?? "")
        let isNew = available != release
        available = release
        // Tell the user once per version (not every day).
        let key = "updates.announced"
        if userInitiated || (isNew && UserDefaults.standard.string(forKey: key) != version) {
            UserDefaults.standard.set(version, forKey: key)
            onFound?(release)
        }
    }

    /// Numeric compare of "1.2.10" style versions.
    nonisolated static func isNewer(_ a: String, than b: String) -> Bool {
        func parts(_ v: String) -> [Int] {
            v.split(separator: ".").map { part in Int(part.prefix { ch in ch.isNumber }) ?? 0 }
        }
        let x = parts(a), y = parts(b)
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }
}

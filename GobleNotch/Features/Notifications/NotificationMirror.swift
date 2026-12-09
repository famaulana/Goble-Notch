import AppKit
import Observation
import SQLite3

/// One notification another app posted, read back from macOS's own Notification Center.
struct MirroredNotification: Identifiable, Equatable {
    let id: Int64
    let bundleID: String
    let appName: String
    let title: String
    let subtitle: String
    let body: String
    let date: Date
}

/// Shows other apps' notifications in the notch.
///
/// macOS has no API for reading other apps' notifications, so this reads the Notification
/// Center database (the same list you see in Notification Center) **read-only**:
///   macOS 15+: ~/Library/Group Containers/group.com.apple.usernoted/db2/db
///   macOS 14:  $DARWIN_USER_DIR/com.apple.notificationcenter/db2/db
/// That needs Full Disk Access. Nothing is written, stored or sent anywhere; the list lives
/// in memory only. A file-system source on the database's WAL wakes this up when a new
/// notification lands: no polling.
///
/// To stop the macOS banners themselves, the user turns on a Focus (Do Not Disturb) or sets
/// an app's alert style to None. Notifications still reach Notification Center, so they
/// still show up here.
@Observable
@MainActor
final class NotificationMirror: NotchFeature {
    enum Status: Equatable { case off, needsAccess, running }

    private(set) var items: [MirroredNotification] = []
    private(set) var status: Status = .off
    /// The newest notification, shown in the closed notch's ears for a few seconds.
    private(set) var flash: MirroredNotification?
    /// Apps seen so far (bundle id → name), for the per-app switches in Settings.
    private(set) var seenApps: [String: String] = [:]

    weak var env: AppEnvironment?
    @ObservationIgnored private var lastID: Int64 = 0
    @ObservationIgnored private var dbPath: String?
    @ObservationIgnored private var source: DispatchSourceFileSystemObject?
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private var flashTask: Task<Void, Never>?
    @ObservationIgnored private var icons: [String: NSImage] = [:]
    /// Bumped on every reconcile; a probe that finishes after a newer reconcile is dropped.
    @ObservationIgnored private var generation = 0

    static let maxItems = 40
    static let flashSeconds = 6.0

    var page: PageID? { .notifications }

    var ear: EarState? {
        guard let n = flash else { return nil }
        return EarState(priority: .notification, left: .image(icon(for: n.bundleID)),
                        right: .text(n.title.isEmpty ? n.appName : n.title))
    }

    func start() { reconcile() }

    func pageWillAppear() { if status == .needsAccess { reconcile() } }

    /// Start or stop to match Settings; also re-checks Full Disk Access.
    /// The SQLite probe runs off the main thread, once per candidate path.
    func reconcile() {
        stop()
        generation += 1
        let gen = generation
        guard env?.settings.notificationsEnabled == true else { status = .off; return }
        // Demo mode: cards come from DemoData (DemoDirector); the real database is never opened.
        if DemoMode.isEnabled {
            status = .running
            if items.isEmpty { items = DemoData.olderNotifications() }
            return
        }
        Task.detached(priority: .utility) {
            var probe: (path: String, maxID: Int64)?
            for p in Self.databasePaths() {
                if let id = Self.maxRecordID(at: p) { probe = (p, id); break }
            }
            let found = probe
            await MainActor.run { [weak self] in
                guard let self, gen == self.generation else { return }
                guard let found else { self.status = .needsAccess; return }
                self.dbPath = found.path
                self.lastID = found.maxID                // only notifications from now on
                self.status = .running
                self.watch()
            }
        }
    }

    private func stop() {
        source?.cancel()
        source = nil
        pending?.cancel()
    }

    func clear() {
        withNotchAnimation(.notchQuick) { items.removeAll() }
        flash = nil
    }

    func remove(_ n: MirroredNotification) {
        withNotchAnimation(.notchQuick) { items.removeAll { $0.id == n.id } }
    }

    /// Opens the app that sent it (macOS doesn't let other apps open the exact notification).
    func open(_ n: MirroredNotification) {
        // Demo cards are fake: don't launch the real app on camera.
        guard !DemoMode.isEnabled else { remove(n); return }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: n.bundleID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        remove(n)
    }

    func icon(for bundleID: String) -> NSImage {
        if let hit = icons[bundleID] { return hit }
        let image = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
            .map { NSWorkspace.shared.icon(forFile: $0.path) }
            ?? NSImage(systemSymbolName: "bell.fill", accessibilityDescription: nil) ?? NSImage()
        icons[bundleID] = image
        return image
    }

    /// Demo mode: show one fake notification exactly like a real new one (ears + peek card).
    func demoDeliver(_ n: MirroredNotification) {
        guard DemoMode.isEnabled else { return }
        let fresh = MirroredNotification(id: max(lastID, 0) + 1, bundleID: n.bundleID, appName: n.appName,
                                         title: n.title, subtitle: n.subtitle, body: n.body, date: .now)
        add([fresh])
    }

    // MARK: Watching

    /// The database is in WAL mode: new notifications are written to "db-wal" first.
    private func watch() {
        guard let dbPath else { return }
        let wal = dbPath + "-wal"
        let target = FileManager.default.fileExists(atPath: wal) ? wal : dbPath
        let fd = Darwin.open(target, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd,
                                                            eventMask: [.write, .extend, .delete, .rename], queue: .main)
        src.setEventHandler { [weak self, weak src] in
            let event = src?.data ?? []
            MainActor.assumeIsolated {
                guard let self else { return }
                if event.contains(.delete) || event.contains(.rename) {
                    self.watch()                         // WAL was checkpointed/replaced: re-attach
                }
                self.scheduleRead()
            }
        }
        src.setCancelHandler { Darwin.close(fd) }
        src.resume()
        source?.cancel()
        source = src
    }

    /// Notification Center writes a few times per notification: settle, then read once.
    private func scheduleRead() {
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            self?.readNew()
        }
    }

    private func readNew() {
        guard let dbPath else { return }
        let after = lastID
        Task.detached(priority: .utility) {
            let rows = Self.records(at: dbPath, after: after)
            await MainActor.run { [weak self] in self?.add(rows) }
        }
    }

    private func add(_ rows: [MirroredNotification]) {
        guard let newest = rows.last else { return }
        lastID = max(lastID, newest.id)
        let excluded = Set(env?.settings.notificationsExcluded ?? [])
        let own = Bundle.main.bundleIdentifier ?? ""
        var fresh: [MirroredNotification] = []
        for n in rows {
            seenApps[n.bundleID] = n.appName
            guard n.bundleID != own, !excluded.contains(n.bundleID), !(n.title.isEmpty && n.body.isEmpty) else { continue }
            fresh.append(n)
        }
        guard let latest = fresh.last else { return }
        Log.feature.info("Notification from \(latest.bundleID, privacy: .public) (\(fresh.count, privacy: .public) new)")
        withNotchAnimation(.notchQuick) {
            items.insert(contentsOf: fresh.reversed(), at: 0)
            if items.count > Self.maxItems { items.removeLast(items.count - Self.maxItems) }
            flash = latest
        }
        flashTask?.cancel()
        flashTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.flashSeconds))
            guard !Task.isCancelled else { return }
            withNotchAnimation(.notchQuick) { self?.flash = nil }
        }
    }

    // MARK: Database (read-only, off the main thread)

    nonisolated static func databasePaths() -> [String] {
        var paths = [FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Group Containers/group.com.apple.usernoted/db2/db").path]
        var buffer = [CChar](repeating: 0, count: 1024)
        if confstr(_CS_DARWIN_USER_DIR, &buffer, buffer.count) > 0 {
            paths.append(String(cString: buffer) + "com.apple.notificationcenter/db2/db")
        }
        return paths
    }

    private nonisolated static func openReadOnly(_ path: String) -> OpaquePointer? {
        var db: OpaquePointer?
        let uri = "file:" + (path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path) + "?mode=ro"
        guard sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK else {
            sqlite3_close(db)
            return nil
        }
        sqlite3_busy_timeout(db, 200)
        return db
    }

    /// nil when the database can't be read (no Full Disk Access, or not there).
    nonisolated static func maxRecordID(at path: String) -> Int64? {
        guard let db = openReadOnly(path) else { return nil }
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT IFNULL(MAX(rec_id), 0) FROM record", -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return sqlite3_column_int64(stmt, 0)
    }

    nonisolated static func records(at path: String, after: Int64) -> [MirroredNotification] {
        guard let db = openReadOnly(path) else { return [] }
        defer { sqlite3_close(db) }
        let sql = """
            SELECT r.rec_id, a.identifier, r.data, r.delivered_date
            FROM record r JOIN app a ON a.app_id = r.app_id
            WHERE r.rec_id > ?1 ORDER BY r.rec_id LIMIT 50
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, after)
        var out: [MirroredNotification] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let id = sqlite3_column_int64(stmt, 0)
            let bundle = sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? ""
            var data = Data()
            if let blob = sqlite3_column_blob(stmt, 2) {
                data = Data(bytes: blob, count: Int(sqlite3_column_bytes(stmt, 2)))
            }
            let delivered = sqlite3_column_double(stmt, 3)
            out.append(parse(id: id, bundle: bundle, data: data,
                             date: delivered > 0 ? Date(timeIntervalSinceReferenceDate: delivered) : .now))
        }
        return out
    }

    /// The record is a binary plist: { app, date, req: { titl, subt, body, … } }.
    nonisolated static func parse(id: Int64, bundle: String, data: Data, date: Date) -> MirroredNotification {
        let plist = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any] ?? [:]
        let req = plist["req"] as? [String: Any] ?? [:]
        let bundleID = (plist["app"] as? String) ?? bundle
        return MirroredNotification(id: id, bundleID: bundleID, appName: appName(for: bundleID),
                                    title: req["titl"] as? String ?? "", subtitle: req["subt"] as? String ?? "",
                                    body: req["body"] as? String ?? "", date: date)
    }

    nonisolated static func appName(for bundleID: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            return bundleID.split(separator: ".").last.map(String.init) ?? bundleID
        }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }
}

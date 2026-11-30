import AppKit
import Observation

struct AppShortcut: Identifiable, Codable, Equatable {
    var id: String { path }
    let path: String
    var name: String { FileManager.default.displayName(atPath: path).replacingOccurrences(of: ".app", with: "") }
}

/// Pinned apps + Apple Shortcuts. Icons cached once at 32 pt.
@Observable
@MainActor
final class AppShortcutsStore: NotchFeature {
    private(set) var apps: [AppShortcut] = []
    private(set) var shortcuts: [String] = []
    @ObservationIgnored private var iconCache: [String: NSImage] = [:]
    @ObservationIgnored private var shortcutsLoaded = false
    private let key = "pinnedApps"

    var page: PageID? { .apps }

    func start() {
        if let data = UserDefaults.standard.data(forKey: key),
           let saved = try? JSONDecoder().decode([AppShortcut].self, from: data) {
            apps = saved.filter { FileManager.default.fileExists(atPath: $0.path) }
        } else {
            // First run: a sensible starter set, only if installed.
            apps = ["/System/Applications/Calendar.app", "/System/Applications/Notes.app",
                    "/Applications/Safari.app", "/System/Applications/Utilities/Terminal.app",
                    "/System/Applications/System Settings.app", "/Applications/Xcode.app"]
                .filter { FileManager.default.fileExists(atPath: $0) }
                .map(AppShortcut.init)
        }
    }

    /// Shortcuts list is read lazily the first time the page opens.
    func pageWillAppear() {
        guard !shortcutsLoaded else { return }
        shortcutsLoaded = true
        Task.detached(priority: .utility) {
            let names = Self.shell("/usr/bin/shortcuts", ["list"])
                .split(separator: "\n").map(String.init).filter { !$0.isEmpty }
            await MainActor.run { [weak self] in self?.shortcuts = Array(names.prefix(8)) }
        }
    }

    func icon(for app: AppShortcut) -> NSImage {
        if let cached = iconCache[app.path] { return cached }
        let icon = NSWorkspace.shared.icon(forFile: app.path)
        icon.size = NSSize(width: 32, height: 32)
        iconCache[app.path] = icon
        return icon
    }

    func launch(_ app: AppShortcut) {
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: app.path),
                                           configuration: NSWorkspace.OpenConfiguration())
    }

    func runShortcut(_ name: String) {
        Task.detached(priority: .userInitiated) { _ = Self.shell("/usr/bin/shortcuts", ["run", name]) }
    }

    func addViaPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK else { return }
        let new = panel.urls.map { AppShortcut(path: $0.path) }.filter { !apps.contains($0) }
        withNotchAnimation(.notchQuick) { apps.append(contentsOf: new) }
        save()
    }

    func remove(_ app: AppShortcut) {
        withNotchAnimation(.notchQuick) { apps.removeAll { $0 == app } }
        save()
    }

    func move(from: Int, to: Int) {
        guard apps.indices.contains(from), apps.indices.contains(to) else { return }
        apps.insert(apps.remove(at: from), at: to)
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(apps) { UserDefaults.standard.set(data, forKey: key) }
    }

    nonisolated private static func shell(_ path: String, _ args: [String]) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = Pipe()
        guard (try? p.run()) != nil else { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
}

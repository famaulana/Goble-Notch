import AppKit
import Observation
import SwiftUI

/// Quick note scratchpad, saved to Application Support/GobleNotch/notes.txt (debounced).
@Observable
@MainActor
final class NotesStore {
    var text: String { didSet { scheduleSave() } }
    @ObservationIgnored private var saveTask: Task<Void, Never>?

    private static let url: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Goble Notch", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("notes.txt")
    }()

    init() {
        // Demo mode: sample text in memory; the real notes file is neither read nor written.
        text = DemoMode.isEnabled ? DemoData.quickNote : (try? String(contentsOf: Self.url, encoding: .utf8)) ?? ""
    }

    private func scheduleSave() {
        guard !DemoMode.isEnabled else { return }
        saveTask?.cancel()
        let snapshot = text
        saveTask = Task {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            try? snapshot.write(to: Self.url, atomically: true, encoding: .utf8)
        }
    }
}

/// Screen colour picker (system loupe via NSColorSampler) + recent colours. Click a swatch
/// to copy its HEX.
@Observable
@MainActor
final class ColorPickerStore {
    private(set) var recent: [String]
    @ObservationIgnored private let key = "colorPicker.recent"

    init() {
        recent = DemoMode.isEnabled ? DemoData.recentColors : UserDefaults.standard.stringArray(forKey: "colorPicker.recent") ?? []
    }

    func pick(onPicked: @escaping (String) -> Void) {
        NSColorSampler().show { [weak self] color in
            guard let color, let self else { return }
            let hex = Color(nsColor: color).hexString
            MainActor.assumeIsolated {
                self.remember(hex)
                self.copy(hex)
                onPicked(hex)
            }
        }
    }

    func copy(_ hex: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("#" + hex, forType: .string)
    }

    private func remember(_ hex: String) {
        recent.removeAll { $0 == hex }
        recent.insert(hex, at: 0)
        recent = Array(recent.prefix(6))
        if !DemoMode.isEnabled { UserDefaults.standard.set(recent, forKey: key) }
    }
}

/// The Widgets page feature: owns the four widget models and their lifecycle.
@MainActor
final class WidgetsHub: NotchFeature {
    // Lazy: nothing (notes file read, location manager, stats) is created until the
    // Widgets page or Settings first needs it.
    private(set) lazy var weather: WeatherService = {
        let w = WeatherService()
        w.settings = settings
        return w
    }()
    private(set) lazy var stats = SystemStats()
    private(set) lazy var notes = NotesStore()
    private(set) lazy var colors = ColorPickerStore()
    private weak var settings: AppSettings?

    var page: PageID? { .widgets }

    func configure(settings: AppSettings) { self.settings = settings }

    func pageWillAppear() {
        stats.start()
        weather.pageActive = true
        weather.refreshIfStale()
    }

    func pageDidDisappear() {
        stats.stop()
        weather.pageActive = false
    }
}

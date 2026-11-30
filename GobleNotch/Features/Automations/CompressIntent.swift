import AppIntents
import Foundation
import UniformTypeIdentifiers

/// "Compress with Goble Notch" in the Shortcuts app (Goble Pro → Automations).
/// Works on images, videos and PDFs; returns the smaller copies. Originals are kept.
struct CompressFilesIntent: AppIntent {
    static let title: LocalizedStringResource = "Compress Files with Goble Notch"

    @Parameter(title: "Files", supportedContentTypes: [.image, .movie, .pdf])
    var files: [IntentFile]

    /// One of your Goble presets, like “Under 10 MB”. Empty = the normal Compress.
    @Parameter(title: "Preset name")
    var presetName: String?

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<[IntentFile]> {
        guard ProStore.current?.has(.automations) == true else {
            throw IntentError.needsPro
        }
        let defaults = AppSettings()
        let preset = presetName.flatMap { name in
            defaults.presets.first { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }
        }
        let settings = CompressionSettings(quality: defaults.jpegQuality, maxDimension: defaults.maxImageDimension,
                                           level: defaults.compressionLevel)
        let service = CompressionService()
        var results: [IntentFile] = []
        for file in files {
            // Shortcuts may hand over data without a path: write it to a temp file first.
            let url: URL
            if let fileURL = file.fileURL {
                url = fileURL
            } else {
                url = FileManager.default.temporaryDirectory.appendingPathComponent(file.filename)
                try file.data.write(to: url)
            }
            let action: FileAction = preset.map(FileAction.preset) ?? .compress
            let output = try await FileActionRunner.perform(action, url: url, settings: settings, service: service,
                                                            progress: { _ in })
            let result = output ?? url          // already as small as it gets → hand back the original
            results.append(IntentFile(fileURL: result, filename: result.lastPathComponent))
        }
        return .result(value: results)
    }

    enum IntentError: Error, CustomLocalizedStringResourceConvertible {
        case needsPro
        var localizedStringResource: LocalizedStringResource {
            "Compressing from Shortcuts is part of Goble Pro. Open Goble Notch → Settings → Goble Pro."
        }
    }
}

/// Makes the action show up in Shortcuts and Spotlight without setup.
struct GobleShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: CompressFilesIntent(),
                    phrases: ["Compress files with \(.applicationName)"],
                    shortTitle: "Compress Files",
                    systemImageName: "arrow.down.right.and.arrow.up.left")
    }
}

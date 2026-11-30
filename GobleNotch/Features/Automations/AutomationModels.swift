import Foundation

/// A saved recipe like "Under 10 MB" or "Instagram 1080". Shows up as a Shake-to-Act
/// bubble, a watch-folder action and a Shortcuts option (Goble Pro → Automations).
struct CompressionPreset: Codable, Hashable, Identifiable, Sendable {
    var id: UUID
    var name: String
    var symbol: String
    /// Keep shrinking until the file is under this many MB (nil = one pass).
    var targetMB: Double?
    /// Long edge in pixels for images (videos pick the closest export size).
    var maxDimension: Int?
    /// Image output: "jpg", "webp", "heic", "png" (nil = JPEG, or HEIC when the image has transparency).
    var format: String?
    /// FileKind raw values this preset handles: "image", "video", "pdf".
    var kinds: [String]
    var showInShake: Bool

    init(id: UUID = UUID(), name: String, symbol: String = "slider.horizontal.3", targetMB: Double? = nil,
         maxDimension: Int? = nil, format: String? = nil, kinds: [String] = ["image", "video", "pdf"],
         showInShake: Bool = true) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.targetMB = targetMB
        self.maxDimension = maxDimension
        self.format = format
        self.kinds = kinds
        self.showInShake = showInShake
    }

    /// Filename suffix for outputs, e.g. "-under-10mb".
    var suffix: String {
        let slug = name.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }
        return "-" + String(slug).split(separator: "-").joined(separator: "-")
    }

    func handles(_ kind: FileKind) -> Bool { kinds.contains(kind.rawValue) }

    var summary: String {
        var parts: [String] = []
        if let targetMB { parts.append("under \(targetMB.formatted()) MB") }
        if let maxDimension { parts.append("\(maxDimension) px") }
        if let format { parts.append(format.uppercased()) }
        return parts.isEmpty ? "Compress" : parts.joined(separator: " · ")
    }

    static let builtIns: [CompressionPreset] = [
        CompressionPreset(id: UUID(uuidString: "6A0F2A4E-0000-4000-8000-000000000001")!, name: "Under 10 MB",
                          symbol: "envelope", targetMB: 10),
        CompressionPreset(id: UUID(uuidString: "6A0F2A4E-0000-4000-8000-000000000002")!, name: "Instagram",
                          symbol: "camera", maxDimension: 1080, format: "jpg", kinds: ["image", "video"]),
        CompressionPreset(id: UUID(uuidString: "6A0F2A4E-0000-4000-8000-000000000003")!, name: "Web",
                          symbol: "globe", maxDimension: 1600, format: "webp", kinds: ["image"], showInShake: false),
        CompressionPreset(id: UUID(uuidString: "6A0F2A4E-0000-4000-8000-000000000004")!, name: "Email 5 MB",
                          symbol: "paperplane", targetMB: 5, showInShake: false),
    ]
}

/// A folder Goble watches: new images, videos and PDFs dropped in get compressed.
struct WatchFolder: Codable, Hashable, Identifiable {
    var id: UUID = UUID()
    var path: String
    /// nil = the normal Compress action.
    var presetID: UUID?
    /// Replace the original (it goes to the Trash) instead of saving a "-min" copy next to it.
    var replaceOriginal: Bool = true
    var enabled: Bool = true

    var url: URL { URL(fileURLWithPath: path) }
    var displayName: String { (path as NSString).abbreviatingWithTildeInPath }

    /// Where macOS saves screenshots (System Settings or ⇧⌘5 → Options), Desktop by default.
    static var screenshotsFolder: URL {
        if let custom = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location"), !custom.isEmpty {
            return URL(fileURLWithPath: (custom as NSString).expandingTildeInPath)
        }
        return FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
    }
}

import AppKit
import Observation
import QuickLookThumbnailing
import UniformTypeIdentifiers

@Observable
@MainActor
final class ShelfItem: Identifiable {
    let id = UUID()
    let url: URL
    let bytes: Int64
    /// Set when this item is the output of an action (shows before → after).
    var originalBytes: Int64?
    var thumbnail: NSImage?

    init(url: URL, originalBytes: Int64? = nil) {
        self.url = url
        self.originalBytes = originalBytes
        self.bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
    }

    var name: String { url.lastPathComponent }
    var type: UTType? { UTType(filenameExtension: url.pathExtension) }

    /// QuickLook thumbnail at display size (56 pt @2x), generated off the main thread.
    func loadThumbnail() {
        guard thumbnail == nil else { return }
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 56, height: 56),
                                                   scale: 2, representationTypes: .thumbnail)
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [weak self] rep, _ in
            guard let cg = rep?.cgImage else { return }
            let image = NSImage(cgImage: cg, size: CGSize(width: 56, height: 56))
            Task { @MainActor in self?.thumbnail = image }
        }
    }
}

/// Files kept in the notch. Holds URLs only (never file contents).
@Observable
@MainActor
final class ShelfStore: NotchFeature {
    private(set) var items: [ShelfItem] = []

    var page: PageID? { .shelf }

    var totalBytes: Int64 { items.reduce(0) { $0 + $1.bytes } }

    var ear: EarState? {
        guard let last = items.last else { return nil }
        return EarState(priority: .shelf,
                        left: last.thumbnail.map(EarGlyph.image) ?? .symbol("doc"),
                        right: .text("\(items.count)"))
    }

    /// Demo mode: start with a few of the demo files (when ~/Desktop/Goble Demo exists).
    func start() {
        if DemoMode.isEnabled { add(DemoData.shelfFiles) }
    }

    func add(_ urls: [URL], originalBytes: [URL: Int64] = [:]) {
        let existing = Set(items.map(\.url))
        for url in urls where !existing.contains(url) {
            let item = ShelfItem(url: url, originalBytes: originalBytes[url])
            item.loadThumbnail()
            withNotchAnimation(.notchQuick) { items.append(item) }
        }
    }

    func remove(_ item: ShelfItem) {
        withNotchAnimation(.notchQuick) { items.removeAll { $0.id == item.id } }
    }

    func clear() { withNotchAnimation(.notchQuick) { items.removeAll() } }

    func revealInFinder(_ item: ShelfItem) {
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }

    func airDrop(_ urls: [URL]) {
        guard let service = NSSharingService(named: .sendViaAirDrop), service.canPerform(withItems: urls) else { return }
        NSApp.activate(ignoringOtherApps: true) // AirDrop sheet needs an active app
        service.perform(withItems: urls)
    }
}

extension Int64 {
    var formattedBytes: String { ByteCountFormatter.string(fromByteCount: self, countStyle: .file) }
}

import AppKit
import Observation
import UniformTypeIdentifiers

struct ActionOptions: Sendable {
    var aggressive = false      // ⌥ while dropping
    var keepOriginal = false    // ⇧ while dropping (originals are never overwritten anyway; ⇧ also skips trashing temp)
    var targetBytes: Int64?     // presets like "< 10 MB for WhatsApp"
    var maxDimension: Int?

    init(aggressive: Bool = false, keepOriginal: Bool = false, targetBytes: Int64? = nil, maxDimension: Int? = nil) {
        self.aggressive = aggressive
        self.keepOriginal = keepOriginal
        self.targetBytes = targetBytes
        self.maxDimension = maxDimension
    }

    init(modifiers: NSEvent.ModifierFlags) {
        self.init(aggressive: modifiers.contains(.option), keepOriginal: modifiers.contains(.shift))
    }
}

struct CompressionSettings: Sendable {
    var quality: Double                 // video / conversions
    var maxDimension: Int
    var level: CompressionLevel = .balanced
}

@Observable
@MainActor
final class CompressionJob: Identifiable {
    let id = UUID()
    let source: URL
    var progress: Double = 0
    var thumbnail: NSImage?
    init(source: URL) { self.source = source }
}

/// Runs heavy file work off the main thread, max 2 jobs at once, and reports progress
/// to the ears ("compression" has the highest ear priority).
@Observable
@MainActor
final class CompressionService: NotchFeature {
    private(set) var jobs: [CompressionJob] = []
    @ObservationIgnored let limiter = ConcurrencyLimiter(limit: 2)

    var page: PageID? { nil }

    var overallProgress: Double? {
        guard !jobs.isEmpty else { return nil }
        return jobs.reduce(0) { $0 + $1.progress } / Double(jobs.count)
    }

    var ear: EarState? {
        guard let first = jobs.first, let p = overallProgress else { return nil }
        return EarState(priority: .compression,
                        left: first.thumbnail.map(EarGlyph.image) ?? .symbol("doc.zipper"),
                        right: .progress(p))
    }

    func begin(_ url: URL) -> CompressionJob {
        let job = CompressionJob(source: url)
        job.thumbnail = NSWorkspace.shared.icon(forFile: url.path)
        jobs.append(job)
        return job
    }

    func finish(_ job: CompressionJob) { jobs.removeAll { $0.id == job.id } }

    /// Compress one file by type. Returns the output URL, or nil if the result wasn't smaller.
    nonisolated func compress(_ url: URL, settings: CompressionSettings,
                              progress: @escaping @Sendable (Double) -> Void) async throws -> URL? {
        let type = UTType(filenameExtension: url.pathExtension) ?? .data
        if type.conforms(to: .image) {
            if type.conforms(to: .gif) {        // animated GIFs: keep the old path (frames)
                return try await ImageCompressor.compress(url, settings: settings, progress: progress)
            }
            return try await SmartImage.compress(url, level: settings.level, maxDimension: settings.maxDimension,
                                                 progress: progress)
        } else if type.conforms(to: .movie) || type.conforms(to: .video) {
            return try await VideoCompressor.compress(url, aggressive: settings.quality < 0.6, progress: progress)
        } else if type.conforms(to: .pdf) {
            return try await PDFCompressor.compress(url, progress: progress)
        }
        return nil
    }
}

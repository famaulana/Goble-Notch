import AVFoundation
import Foundation
import ImageIO

/// Runs a CompressionPreset on one file. Same engines as Compress (ImageIO, AVFoundation,
/// PDFKit), so nothing new ships in the app. Outputs land next to the original.
enum PresetRunner {
    static func run(_ preset: CompressionPreset, url: URL,
                    progress: @escaping @Sendable (Double) -> Void) async throws -> URL? {
        switch FileActionCatalog.kind(of: url) {
        case .image: return try await image(preset, url, progress)
        case .video: return try await video(preset, url, progress)
        case .pdf: return try await PDFCompressor.compress(url, progress: progress)
        default: return nil
        }
    }

    // MARK: Images: try qualities, then shrink 20 % at a time, until under the target.

    private static func image(_ preset: CompressionPreset, _ url: URL,
                              _ progress: @escaping @Sendable (Double) -> Void) async throws -> URL? {
        let format: ImageCompressor.Format = switch preset.format?.lowercased() {
        case "png": .png
        case "webp": .webp
        case "heic": .heic
        case "jpg", "jpeg": .jpeg
        default: hasTransparency(url) ? .heic : .jpeg
        }
        let size = ImageCompressor.pixelSize(url) ?? CGSize(width: 4096, height: 4096)
        let longEdge = Int(max(size.width, size.height))
        var dimension = min(preset.maxDimension ?? longEdge, longEdge)

        guard let targetMB = preset.targetMB else {
            return try await ImageCompressor.convert(url, to: format, quality: 0.82, maxDimension: dimension,
                                                     onlyIfSmaller: false, suffix: preset.suffix, progress: progress)
        }
        let target = Int64(targetMB * 1_000_000)
        let qualities: [Double] = format == .png ? [1] : [0.85, 0.75, 0.65, 0.55, 0.45]
        for step in 0..<7 {
            for quality in qualities {
                try Task.checkCancellation()
                guard let out = try await ImageCompressor.convert(url, to: format, quality: quality, maxDimension: dimension,
                                                                  onlyIfSmaller: false, suffix: preset.suffix,
                                                                  progress: { _ in }) else { continue }
                if OutputLocation.size(out) <= target { progress(1); return out }
                try? FileManager.default.removeItem(at: out)
            }
            dimension = Int(Double(dimension) * 0.8)
            progress(Double(step + 1) / 8)
        }
        return nil
    }

    private static func hasTransparency(_ url: URL) -> Bool {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else { return false }
        return props[kCGImagePropertyHasAlpha] as? Bool ?? false
    }

    // MARK: Videos: walk down the export sizes until under the target.

    private static let ladder = [AVAssetExportPresetHEVCHighestQuality, AVAssetExportPreset1920x1080,
                                 AVAssetExportPreset1280x720, AVAssetExportPreset960x540, AVAssetExportPreset640x480]

    private static func video(_ preset: CompressionPreset, _ url: URL,
                              _ progress: @escaping @Sendable (Double) -> Void) async throws -> URL? {
        var start = 0
        if let d = preset.maxDimension {
            start = d >= 1080 ? 1 : d >= 720 ? 2 : d >= 540 ? 3 : 4
        }
        let target = preset.targetMB.map { Int64($0 * 1_000_000) }
        let steps = Array(ladder[start...])
        for (i, name) in steps.enumerated() {
            try Task.checkCancellation()
            let base = Double(i) / Double(steps.count), span = 1 / Double(steps.count)
            guard let out = try await VideoCompressor.export(url, preset: name, suffix: preset.suffix,
                                                             progress: { progress(base + $0 * span) }) else { continue }
            if let target, OutputLocation.size(out) > target, i < steps.count - 1 {
                try? FileManager.default.removeItem(at: out)
                continue
            }
            return out
        }
        return nil
    }
}

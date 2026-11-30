import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// ImageIO only: decode straight at the target size, never load NSImage, never cache.
enum ImageCompressor {
    enum Format: String, Sendable { case jpeg, png, heic, webp, avif }

    static func compress(_ url: URL, settings: CompressionSettings,
                         progress: @Sendable (Double) -> Void) async throws -> URL? {
        let keepType = UTType(filenameExtension: url.pathExtension)
        // PNG with alpha stays PNG-ish via HEIC (keeps alpha, far smaller); others → JPEG unless HEIC.
        let format: Format = keepType == .heic ? .heic : (hasAlpha(url) ? .heic : .jpeg)
        return try await convert(url, to: format, quality: settings.quality,
                                 maxDimension: settings.maxDimension, onlyIfSmaller: true, progress: progress)
    }

    static func downscale(_ url: URL, factor: Double, progress: @Sendable (Double) -> Void) async throws -> URL? {
        guard let size = pixelSize(url) else { return nil }
        let target = Int(Double(max(size.width, size.height)) * factor)
        let type = UTType(filenameExtension: url.pathExtension)
        let format: Format = type == .png ? .png : (type == .heic ? .heic : .jpeg)
        return try await convert(url, to: format, quality: 0.85, maxDimension: target,
                                 onlyIfSmaller: false, suffix: "-\(Int(factor * 100))pct", progress: progress)
    }

    static func convert(_ url: URL, to format: Format, quality: Double, maxDimension: Int,
                        onlyIfSmaller: Bool, suffix: String = "-min",
                        progress: @Sendable (Double) -> Void) async throws -> URL? {
        let srcOpts = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, srcOpts) else { throw CocoaError(.fileReadCorruptFile) }
        progress(0.1)

        let thumbOpts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,   // bake EXIF orientation
            kCGImageSourceThumbnailMaxPixelSize: maxDimension,
            kCGImageSourceShouldCacheImmediately: false,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOpts as CFDictionary) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        progress(0.5)
        try Task.checkCancellation()

        let ext = fileExtension(for: format)
        let out = OutputLocation.sibling(of: url, suffix: suffix, ext: ext)
        guard let utType = utType(for: format),
              let dest = CGImageDestinationCreateWithURL(out as CFURL, utType.identifier as CFString, 1, nil) else {
            throw CocoaError(.featureUnsupported)   // e.g. WebP encode is unavailable on this macOS
        }
        var props: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
        // Keep colour profile, drop GPS + maker notes.
        if let meta = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
            props[kCGImagePropertyExifDictionary] = meta[kCGImagePropertyExifDictionary]
        }
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
        progress(1)
        return OutputLocation.finalize(out, original: url, onlyIfSmaller: onlyIfSmaller)
    }

    private static func utType(for f: Format) -> UTType? {
        switch f {
        case .jpeg: .jpeg
        case .png: .png
        case .heic: .heic
        case .webp: .webP
        case .avif: UTType("public.avif")
        }
    }

    private static func fileExtension(for f: Format) -> String {
        switch f {
        case .jpeg: "jpg"
        case .png: "png"
        case .heic: "heic"
        case .webp: "webp"
        case .avif: "avif"
        }
    }

    static func pixelSize(_ url: URL) -> CGSize? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return CGSize(width: w, height: h)
    }

    private static func hasAlpha(_ url: URL) -> Bool {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else { return false }
        return (p[kCGImagePropertyHasAlpha] as? Bool) ?? false
    }
}

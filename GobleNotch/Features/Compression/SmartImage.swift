import CoreGraphics
import Compression
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// How hard to squeeze. Each level is a *visual* target (SSIM vs the original), not a fixed
/// quality number, so every image gets just as much compression as it can take.
enum CompressionLevel: String, CaseIterable, Codable, Sendable {
    case best, balanced, smallest
    var title: String { switch self { case .best: "Best quality"; case .balanced: "Balanced"; case .smallest: "Smallest" } }
    var blurb: String {
        switch self {
        case .best: "Visually identical. Typically 30–50 % smaller."
        case .balanced: "TinyPNG-like: you won't spot the difference. Typically 60–80 % smaller."
        case .smallest: "Maximum savings; fine detail may soften slightly."
        }
    }
    /// Minimum SSIM (1 = identical) the result must keep.
    var ssimTarget: Double { switch self { case .best: 0.992; case .balanced: 0.982; case .smallest: 0.968 } }
    /// pngquant --quality range when that tool is installed.
    var pngquantRange: String { switch self { case .best: "80-95"; case .balanced: "65-90"; case .smallest: "45-80" } }
}

/// TinyPNG-style image compression, Apple frameworks only:
///  • PNG  → 256-colour palette (median cut) + Floyd–Steinberg dithering, alpha kept, written by
///           our own indexed-PNG encoder. Kept only if SSIM ≥ target, else lossless re-encode.
///  • JPEG/HEIC → binary search for the LOWEST quality whose SSIM ≥ target (on a 1024 px proxy),
///           then one full-size encode; metadata stripped except orientation + colour profile.
/// Optional Homebrew tools (pngquant, oxipng, mozjpeg's cjpeg) are used when installed.
enum SmartImage {
    static func compress(_ url: URL, level: CompressionLevel, maxDimension: Int,
                         progress: @Sendable (Double) -> Void) async throws -> URL? {
        let type = UTType(filenameExtension: url.pathExtension) ?? .image
        if type.conforms(to: .png) {
            return try await compressPNG(url, level: level, maxDimension: maxDimension, progress: progress)
        }
        let isHEIC = type.conforms(to: .heic) || type.conforms(to: .heif)
        if !isHEIC && !type.conforms(to: .jpeg) && hasAlpha(url) {
            return try await compressPNG(url, level: level, maxDimension: maxDimension, progress: progress)
        }
        return try await compressLossy(url, as: isHEIC ? .heic : .jpeg, level: level,
                                       maxDimension: maxDimension, progress: progress)
    }

    // MARK: JPEG / HEIC: perceptual quality search

    private static func compressLossy(_ url: URL, as type: UTType, level: CompressionLevel, maxDimension: Int,
                                      progress: @Sendable (Double) -> Void) async throws -> URL? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let full = thumbnail(src, maxPixel: maxDimension),
              let proxy = thumbnail(src, maxPixel: 1024),
              let reference = RGBA(proxy) else { throw CocoaError(.fileReadCorruptFile) }
        progress(0.1)

        // Binary search the lowest quality that still looks the same.
        var lo = 0.30, hi = 0.95, best = 0.95
        for step in 0..<6 {
            try Task.checkCancellation()
            let q = (lo + hi) / 2
            guard let data = encode(proxy, type: type, quality: q, metadataFrom: nil),
                  let back = decode(data), let test = RGBA(back) else { break }
            if ssim(reference, test) >= level.ssimTarget { best = q; hi = q } else { lo = q }
            progress(0.1 + 0.6 * Double(step + 1) / 6)
        }

        let ext = type == .heic ? "heic" : "jpg"
        let out = OutputLocation.sibling(of: url, suffix: "-min", ext: ext)
        if type == .jpeg, let cjpeg = ExternalTools.mozjpeg, let tmp = writeTemp(full, type: .png) {
            // mozjpeg squeezes ~10 % more out of the same quality.
            _ = ExternalTools.run(cjpeg, ["-quality", String(Int(best * 100)), "-optimize", "-progressive",
                                          "-outfile", out.path, tmp.path])
            try? FileManager.default.removeItem(at: tmp)
        }
        if !FileManager.default.fileExists(atPath: out.path) {
            guard let data = encode(full, type: type, quality: best, metadataFrom: src) else { throw CocoaError(.fileWriteUnknown) }
            try data.write(to: out)
        }
        progress(1)
        return OutputLocation.finalize(out, original: url, onlyIfSmaller: true)
    }

    // MARK: PNG: palette quantization

    private static func compressPNG(_ url: URL, level: CompressionLevel, maxDimension: Int,
                                    progress: @Sendable (Double) -> Void) async throws -> URL? {
        let out = OutputLocation.sibling(of: url, suffix: "-min", ext: "png")

        // Prefer pngquant (+ oxipng) when installed.
        if let pq = ExternalTools.pngquant {
            let status = ExternalTools.run(pq, ["--quality=\(level.pngquantRange)", "--speed", "1", "--strip",
                                                "--skip-if-larger", "--force", "--output", out.path, "--", url.path])
            if status == 0 {
                if let oxi = ExternalTools.oxipng { _ = ExternalTools.run(oxi, ["-o", "3", "--strip", "safe", out.path]) }
                progress(1)
                return OutputLocation.finalize(out, original: url, onlyIfSmaller: true)
            }
        }

        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = thumbnail(src, maxPixel: maxDimension),
              let pixels = RGBA(image) else { throw CocoaError(.fileReadCorruptFile) }
        progress(0.15)
        try Task.checkCancellation()

        var wrote = false
        if pixels.width * pixels.height <= 40_000_000 {
            let palette = Quantizer.palette(from: pixels, colors: 256)
            progress(0.45)
            try Task.checkCancellation()
            let indices = Quantizer.map(pixels, palette: palette, dither: true)
            progress(0.75)
            let preview = Quantizer.render(indices, palette: palette, width: pixels.width, height: pixels.height)
            if ssim(pixels, preview) >= level.ssimTarget - 0.01 {        // palettes are judged a bit softer
                try PNGWriter.writeIndexed(width: pixels.width, height: pixels.height,
                                           palette: palette, indices: indices, to: out)
                wrote = true
            }
        }
        if !wrote {
            // Can't palette it without visible loss: lossless re-encode, metadata stripped.
            guard let data = encode(image, type: .png, quality: 1, metadataFrom: nil) else { throw CocoaError(.fileWriteUnknown) }
            try data.write(to: out)
        }
        if let oxi = ExternalTools.oxipng { _ = ExternalTools.run(oxi, ["-o", "3", "--strip", "safe", out.path]) }
        progress(1)
        return OutputLocation.finalize(out, original: url, onlyIfSmaller: true)
    }

    // MARK: ImageIO helpers

    static func thumbnail(_ src: CGImageSource, maxPixel: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(src, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: false,
        ] as CFDictionary)
    }

    static func encode(_ image: CGImage, type: UTType, quality: Double, metadataFrom src: CGImageSource?) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { return nil }
        var props: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
        if let src, let meta = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
           let profile = meta[kCGImagePropertyProfileName] {
            props[kCGImagePropertyProfileName] = profile          // keep colour profile name only
        }
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }

    static func decode(_ data: Data) -> CGImage? {
        guard let s = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(s, 0, nil)
    }

    private static func writeTemp(_ image: CGImage, type: UTType) -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        guard let data = encode(image, type: type, quality: 1, metadataFrom: nil), (try? data.write(to: url)) != nil else { return nil }
        return url
    }

    private static func hasAlpha(_ url: URL) -> Bool {
        guard let s = CGImageSourceCreateWithURL(url as CFURL, nil),
              let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any] else { return false }
        return (p[kCGImagePropertyHasAlpha] as? Bool) ?? false
    }

    // MARK: SSIM (luma, 8×8 windows, stride 4): the "does it look the same" score

    static func ssim(_ a: RGBA, _ b: RGBA) -> Double {
        guard a.width == b.width, a.height == b.height, a.width >= 8, a.height >= 8 else { return 0 }
        let c1 = 6.5025, c2 = 58.5225                    // (0.01·255)², (0.03·255)²
        // Luma composited over mid-grey, so transparent areas compare by what you'd actually see.
        func luma(_ p: RGBA, _ i: Int) -> Double {
            let l = Double(p.data[i]) * 0.299 + Double(p.data[i + 1]) * 0.587 + Double(p.data[i + 2]) * 0.114
            let a = Double(p.data[i + 3]) / 255
            return l * a + 128 * (1 - a)
        }
        var total = 0.0, count = 0
        var y = 0
        while y + 8 <= a.height {
            var x = 0
            while x + 8 <= a.width {
                var ma = 0.0, mb = 0.0, va = 0.0, vb = 0.0, cov = 0.0
                for yy in y..<(y + 8) {
                    for xx in x..<(x + 8) {
                        let i = (yy * a.width + xx) * 4
                        let la = luma(a, i), lb = luma(b, i)
                        ma += la; mb += lb; va += la * la; vb += lb * lb; cov += la * lb
                    }
                }
                let n = 64.0
                ma /= n; mb /= n
                va = va / n - ma * ma; vb = vb / n - mb * mb; cov = cov / n - ma * mb
                total += ((2 * ma * mb + c1) * (2 * cov + c2)) / ((ma * ma + mb * mb + c1) * (va + vb + c2))
                count += 1
                x += 4
            }
            y += 4
        }
        return count > 0 ? total / Double(count) : 0
    }
}

/// Straight-alpha RGBA8 pixel buffer.
struct RGBA {
    let width: Int
    let height: Int
    var data: [UInt8]

    init(width: Int, height: Int, data: [UInt8]) { self.width = width; self.height = height; self.data = data }

    init?(_ image: CGImage) {
        width = image.width; height = image.height
        var buf = [UInt8](repeating: 0, count: width * height * 4)
        let (w, h) = (width, height)
        // The context must only use the buffer inside this closure (pointer lifetime).
        let ok = buf.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        // Un-premultiply so the palette stores real colours.
        for i in stride(from: 0, to: buf.count, by: 4) {
            let a = Int(buf[i + 3])
            if a > 0 && a < 255 {
                buf[i] = UInt8(min(255, Int(buf[i]) * 255 / a))
                buf[i + 1] = UInt8(min(255, Int(buf[i + 1]) * 255 / a))
                buf[i + 2] = UInt8(min(255, Int(buf[i + 2]) * 255 / a))
            }
        }
        data = buf
    }
}

import AppKit
import AVFoundation
import CoreGraphics
import ImageIO
import PDFKit
import UniformTypeIdentifiers

/// Output formats for "Convert to…". Which ones are offered depends on the input kind.
enum ConvertFormat: String, CaseIterable, Hashable, Sendable {
    case jpg, png, heic, webp, tiff, pdf     // images (pdf = images → one PDF)
    case gif, mp4, mov, m4a, wav             // video / audio
    case txt, rtf, html, docx                // text documents (and PDF → txt)

    var title: String { rawValue.uppercased() }
    var ext: String { rawValue }

    var symbol: String {
        switch self {
        case .jpg, .png, .heic, .webp, .tiff: "photo"
        case .pdf: "doc.richtext"
        case .gif: "photo.stack"
        case .mp4, .mov: "film"
        case .m4a, .wav: "waveform"
        case .txt, .rtf, .html, .docx: "doc.text"
        }
    }

    /// What each kind of file can become.
    static func targets(for kind: FileKind) -> [ConvertFormat] {
        switch kind {
        case .image: [.jpg, .png, .heic, .webp, .pdf, .tiff]
        case .pdf: [.png, .jpg, .txt]
        case .video: [.mp4, .mov, .gif, .m4a]
        case .audio: [.m4a, .wav]
        case .document: [.txt, .rtf, .html, .docx, .pdf]
        case .other: []
        }
    }

    /// The format a file already is (jpeg → jpg, heif → heic, tif → tiff, htm → html).
    static func of(_ url: URL) -> ConvertFormat? {
        switch url.pathExtension.lowercased() {
        case "jpg", "jpeg", "jpe": .jpg
        case "heic", "heif", "hif": .heic
        case "tif", "tiff": .tiff
        case "htm", "html": .html
        case let e: ConvertFormat(rawValue: e)
        }
    }

    /// Image types ImageIO can encode on this Mac (WebP writing depends on the macOS version).
    private static let writableTypes: Set<String> =
        Set((CGImageDestinationCopyTypeIdentifiers() as? [String]) ?? [])

    static var imageIOWritesWebP: Bool { writableTypes.contains(UTType.webP.identifier) }

    /// Only offer formats this Mac can actually produce, so a choice never silently fails.
    var isAvailable: Bool {
        switch self {
        case .webp: Self.imageIOWritesWebP || ExternalTools.cwebp != nil
        case .heic: Self.writableTypes.contains(UTType.heic.identifier)
        default: true
        }
    }
}

enum ConvertError: LocalizedError {
    case alreadyInFormat(ConvertFormat), unreadable, unsupported(ConvertFormat), writeFailed

    var errorDescription: String? {
        switch self {
        case .alreadyInFormat(let f): "Already \(f.title)"
        case .unreadable: "Couldn't read that file"
        case .unsupported(.webp): "WebP needs: brew install webp"
        case .unsupported(let f): "This Mac can't write \(f.title)"
        case .writeFailed: "Couldn't save the converted file"
        }
    }
}

/// All conversions use Apple frameworks or built-in tools (ImageIO, PDFKit, AVFoundation,
/// /usr/bin/textutil). Outputs go next to the original; the original is never touched.
enum Converter {
    static func convert(_ url: URL, to format: ConvertFormat,
                        progress: @escaping @Sendable (Double) -> Void) async throws -> URL? {
        if ConvertFormat.of(url) == format { throw ConvertError.alreadyInFormat(format) }
        guard format.isAvailable else { throw ConvertError.unsupported(format) }
        switch FileActionCatalog.kind(of: url) {
        case .image:
            if format == .pdf { return try imagesToPDF([url], progress: progress) }
            return try imageTo(url, format, progress: progress)
        case .pdf:
            return format == .txt ? try pdfToText(url) : try pdfToImages(url, format, progress: progress)
        case .video:
            switch format {
            case .mp4: return try await VideoCompressor.toMP4(url, progress: progress)
            case .gif: return try await VideoCompressor.toGIF(url, progress: progress)
            case .mov: return try await export(url, preset: AVAssetExportPresetPassthrough, type: .mov, ext: "mov", progress: progress)
            case .m4a: return try await export(url, preset: AVAssetExportPresetAppleM4A, type: .m4a, ext: "m4a", progress: progress)
            default: return nil
            }
        case .audio:
            switch format {
            case .m4a: return try await export(url, preset: AVAssetExportPresetAppleM4A, type: .m4a, ext: "m4a", progress: progress)
            case .wav: return try audioToWAV(url, progress: progress)
            default: return nil
            }
        case .document:
            return format == .pdf ? try await documentToPDF(url) : try textutil(url, format)
        case .other:
            return nil
        }
    }

    // MARK: Images

    /// Any image (HEIC, PNG, JPEG, TIFF, GIF, WebP, RAW…) → another image format.
    /// - Uses the primary image (HEIC bursts / multi-image files), not just index 0.
    /// - Bakes EXIF rotation into the pixels: PNG and WebP viewers often ignore the
    ///   orientation tag, which is why iPhone photos used to come out sideways.
    /// - Keeps the colour profile (Display P3 stays P3) and EXIF/GPS/DPI metadata.
    /// - JPEG: alpha flattened onto white, deep colour drawn down to 8-bit.
    /// - Writes to a temp file, re-reads it to verify, then moves it into place, so a
    ///   failed conversion never leaves a broken file next to the original.
    private static func imageTo(_ url: URL, _ f: ConvertFormat, progress: @Sendable (Double) -> Void) throws -> URL? {
        let type: UTType
        switch f {
        case .jpg: type = .jpeg
        case .png: type = .png
        case .heic: type = .heic
        case .webp: type = .webP
        case .tiff: type = .tiff
        default: return nil
        }
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(src) > 0 else { throw ConvertError.unreadable }
        let index = CGImageSourceGetPrimaryImageIndex(src)
        let props = (CGImageSourceCopyPropertiesAtIndex(src, index, nil) as? [CFString: Any]) ?? [:]
        let orientation = (props[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1

        var image: CGImage
        var baked = false
        if orientation != 1, let rotated = upright(src, index: index, props: props) {
            image = rotated; baked = true
        } else if let plain = CGImageSourceCreateImageAtIndex(src, index, nil) {
            image = plain                       // full bit depth + original colour profile
        } else { throw ConvertError.unreadable }
        progress(0.4)

        if f == .jpg, let eight = jpegReady(image) { image = eight }
        try Task.checkCancellation()

        // Metadata worth keeping; dimensions are recomputed by ImageIO.
        var meta: [CFString: Any] = [:]
        for key in [kCGImagePropertyGPSDictionary, kCGImagePropertyIPTCDictionary,
                    kCGImagePropertyDPIWidth, kCGImagePropertyDPIHeight] { meta[key] = props[key] }
        if var exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            exif[kCGImagePropertyExifPixelXDimension] = nil
            exif[kCGImagePropertyExifPixelYDimension] = nil
            meta[kCGImagePropertyExifDictionary] = exif
        }
        if var tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            if baked { tiff[kCGImagePropertyTIFFOrientation] = 1 }
            meta[kCGImagePropertyTIFFDictionary] = tiff
        }
        meta[kCGImagePropertyOrientation] = baked ? 1 : orientation
        if f != .png && f != .tiff { meta[kCGImageDestinationLossyCompressionQuality] = 0.92 }

        let out = OutputLocation.sibling(of: url, suffix: "", ext: f.ext)
        let tmp = out.deletingLastPathComponent()
            .appendingPathComponent(".goble-\(UUID().uuidString)").appendingPathExtension(f.ext)
        defer { try? FileManager.default.removeItem(at: tmp) }

        if f == .webp && !ConvertFormat.imageIOWritesWebP {
            try webpViaCwebp(image, meta: meta, to: tmp)
        } else {
            guard let dest = CGImageDestinationCreateWithURL(tmp as CFURL, type.identifier as CFString, 1, nil) else {
                throw ConvertError.unsupported(f)
            }
            CGImageDestinationAddImage(dest, image, meta as CFDictionary)
            guard CGImageDestinationFinalize(dest) else { throw ConvertError.writeFailed }
        }
        progress(0.9)

        // Verify: the result must decode and not be empty.
        guard OutputLocation.size(tmp) > 0,
              let check = CGImageSourceCreateWithURL(tmp as CFURL, nil),
              CGImageSourceGetCount(check) > 0,
              CGImageSourceCreateImageAtIndex(check, 0, nil) != nil else { throw ConvertError.writeFailed }
        do { try FileManager.default.moveItem(at: tmp, to: out) } catch { throw ConvertError.writeFailed }
        progress(1)
        return out
    }

    /// Full-size decode with the EXIF orientation applied to the pixels.
    private static func upright(_ src: CGImageSource, index: Int, props: [CFString: Any]) -> CGImage? {
        let w = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let h = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        guard w > 0, h > 0 else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceThumbnailMaxPixelSize: max(w, h),
                                     kCGImageSourceShouldCacheImmediately: true]
        return CGImageSourceCreateThumbnailAtIndex(src, index, opts as CFDictionary)
    }

    /// JPEG can't hold alpha or more than 8 bits: draw onto white, 8-bit, same colour space.
    private static func jpegReady(_ image: CGImage) -> CGImage? {
        let opaque: [CGImageAlphaInfo] = [.none, .noneSkipLast, .noneSkipFirst]
        let hasAlpha = !opaque.contains(image.alphaInfo)
        guard hasAlpha || image.bitsPerComponent > 8 else { return nil }
        let space = (image.colorSpace?.model == .rgb ? image.colorSpace : nil) ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return ctx.makeImage()
    }

    /// Older macOS can read WebP but not write it: hand a lossless PNG to Homebrew's cwebp.
    private static func webpViaCwebp(_ image: CGImage, meta: [CFString: Any], to out: URL) throws {
        guard let cwebp = ExternalTools.cwebp else { throw ConvertError.unsupported(.webp) }
        let png = out.deletingPathExtension().appendingPathExtension("src.png")
        defer { try? FileManager.default.removeItem(at: png) }
        guard let dest = CGImageDestinationCreateWithURL(png as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw ConvertError.writeFailed
        }
        CGImageDestinationAddImage(dest, image, meta as CFDictionary)
        guard CGImageDestinationFinalize(dest),
              ExternalTools.run(cwebp, ["-quiet", "-q", "90", "-metadata", "icc,exif", png.path, "-o", out.path]) == 0
        else { throw ConvertError.writeFailed }
    }

    /// One or many images → one PDF, a page per image, in the order given.
    static func imagesToPDF(_ urls: [URL], progress: @Sendable (Double) -> Void) throws -> URL? {
        guard let first = urls.first else { return nil }
        let doc = PDFDocument()
        for (i, url) in urls.enumerated() {
            guard let img = NSImage(contentsOf: url), let page = PDFPage(image: img) else { continue }
            doc.insert(page, at: doc.pageCount)
            progress(Double(i + 1) / Double(urls.count))
        }
        guard doc.pageCount > 0 else { return nil }
        let out = OutputLocation.sibling(of: first, suffix: urls.count > 1 ? "-combined" : "", ext: "pdf")
        guard doc.write(to: out) else { throw CocoaError(.fileWriteUnknown) }
        return out
    }

    // MARK: PDF

    /// Each page → an image at 200 dpi. One page → one file; several → a folder of pages.
    private static func pdfToImages(_ url: URL, _ f: ConvertFormat, progress: @Sendable (Double) -> Void) throws -> URL? {
        guard f == .png || f == .jpg, let doc = PDFDocument(url: url), doc.pageCount > 0 else { return nil }
        let multi = doc.pageCount > 1
        let base = url.deletingPathExtension().lastPathComponent
        var folder = url.deletingLastPathComponent()
        if multi {
            folder = OutputLocation.sibling(of: url, suffix: "-pages", ext: "")
            if folder.pathExtension.isEmpty == false || folder.lastPathComponent.hasSuffix(".") {
                folder = folder.deletingPathExtension()
            }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let scale: CGFloat = 200 / 72
        for i in 0..<doc.pageCount {
            try Task.checkCancellation()
            guard let page = doc.page(at: i) else { continue }
            let box = page.bounds(for: .mediaBox)
            let w = Int(box.width * scale), h = Int(box.height * scale)
            guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { continue }
            ctx.setFillColor(.white)
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.scaleBy(x: scale, y: scale)
            page.draw(with: .mediaBox, to: ctx)
            guard let image = ctx.makeImage() else { continue }
            let name = multi ? "\(base)-\(String(format: "%03d", i + 1))" : base
            let out = multi ? folder.appendingPathComponent(name).appendingPathExtension(f.ext)
                            : OutputLocation.sibling(of: url, suffix: "", ext: f.ext)
            let type: UTType = f == .png ? .png : .jpeg
            if let dest = CGImageDestinationCreateWithURL(out as CFURL, type.identifier as CFString, 1, nil) {
                CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
                CGImageDestinationFinalize(dest)
            }
            if !multi { progress(1); return out }
            progress(Double(i + 1) / Double(doc.pageCount))
        }
        return folder
    }

    private static func pdfToText(_ url: URL) throws -> URL? {
        guard let text = PDFDocument(url: url)?.string, !text.isEmpty else { return nil }
        let out = OutputLocation.sibling(of: url, suffix: "", ext: "txt")
        try text.write(to: out, atomically: true, encoding: .utf8)
        return out
    }

    // MARK: Audio / video

    private static func export(_ url: URL, preset: String, type: AVFileType, ext: String,
                               progress: @escaping @Sendable (Double) -> Void) async throws -> URL? {
        guard let session = AVAssetExportSession(asset: AVURLAsset(url: url), presetName: preset) else {
            throw CocoaError(.featureUnsupported)
        }
        let out = OutputLocation.sibling(of: url, suffix: "", ext: ext)
        session.outputURL = out
        session.outputFileType = type
        let poll = Task.detached {
            while !Task.isCancelled { progress(Double(session.progress)); try? await Task.sleep(for: .milliseconds(250)) }
        }
        defer { poll.cancel() }
        await session.export()
        if let e = session.error { throw e }
        progress(1)
        return out
    }

    private static func audioToWAV(_ url: URL, progress: @Sendable (Double) -> Void) throws -> URL? {
        let input = try AVAudioFile(forReading: url)
        let format = input.processingFormat
        let out = OutputLocation.sibling(of: url, suffix: "", ext: "wav")
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: format.sampleRate,
                                       AVNumberOfChannelsKey: format.channelCount, AVLinearPCMBitDepthKey: 16,
                                       AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
        let output = try AVAudioFile(forWriting: out, settings: settings,
                                     commonFormat: format.commonFormat, interleaved: format.isInterleaved)
        let frames: AVAudioFrameCount = 32_768
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return nil }
        while input.framePosition < input.length {
            try Task.checkCancellation()
            try input.read(into: buffer, frameCount: frames)
            try output.write(from: buffer)
            progress(Double(input.framePosition) / Double(max(1, input.length)))
        }
        return out
    }

    // MARK: Documents

    /// txt / rtf / html / docx / doc / odt ↔ each other via macOS's textutil.
    private static func textutil(_ url: URL, _ f: ConvertFormat) throws -> URL? {
        guard [.txt, .rtf, .html, .docx].contains(f) else { return nil }
        let out = OutputLocation.sibling(of: url, suffix: "", ext: f.ext)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/textutil")
        p.arguments = ["-convert", f.rawValue, "-output", out.path, url.path]
        try p.run()
        p.waitUntilExit()
        return p.terminationStatus == 0 ? out : nil
    }

    /// Text document → PDF: lay the attributed text out on A4/Letter pages.
    @MainActor
    private static func documentToPDF(_ url: URL) async throws -> URL? {
        let text = try NSAttributedString(url: url, options: [:], documentAttributes: nil)
        let out = OutputLocation.sibling(of: url, suffix: "", ext: "pdf")
        let pageSize = NSPrintInfo.shared.paperSize
        let margin: CGFloat = 54
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: pageSize.width - 2 * margin, height: 1))
        view.textStorage?.setAttributedString(text)
        view.sizeToFit()
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = out
        info.topMargin = margin; info.bottomMargin = margin; info.leftMargin = margin; info.rightMargin = margin
        let op = NSPrintOperation(view: view, printInfo: info)
        op.showsPrintPanel = false
        op.showsProgressPanel = false
        return op.run() ? out : nil
    }
}

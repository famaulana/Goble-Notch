import AppKit
import CoreImage
import UniformTypeIdentifiers
import Vision

/// Every action a dropped file can get. Context-aware lists come from FileActionCatalog.
enum FileAction: Hashable, Identifiable {
    case compress
    case downscale(Double)                 // 0.5 = 50 %
    case convertImage(ImageCompressor.Format)
    case convert(ConvertFormat)            // "Convert to…" (images, PDF, video, audio, documents)
    case removeBackground
    case ocr
    case toMP4, toGIF, mute, speedUp
    case mergePDFs
    case shelf, airDrop, zip, copyPath
    /// A saved preset (Goble Pro → Automations).
    case preset(CompressionPreset)

    var id: String { title }

    var isCompression: Bool {
        switch self {
        case .compress, .preset: true
        default: false
        }
    }

    var title: String {
        switch self {
        case .compress: "Compress"
        case .downscale(let f): "Downscale \(Int(f * 100))%"
        case .convertImage(let f): "To \(f.rawValue.uppercased())"
        case .convert(let f): "To \(f.title)"
        case .removeBackground: "Cut out"
        case .ocr: "Text"
        case .toMP4: "To MP4"
        case .toGIF: "To GIF"
        case .mute: "Mute"
        case .speedUp: "2× speed"
        case .mergePDFs: "Merge"
        case .shelf: "Shelf"
        case .airDrop: "AirDrop"
        case .zip: "Zip"
        case .copyPath: "Copy path"
        case .preset(let p): p.name
        }
    }

    /// Longer, self-explaining names for menus (bubbles use the short `title`).
    var menuTitle: String {
        switch self {
        case .removeBackground: "Remove Background"
        case .ocr: "Copy Text (OCR)"
        case .mute: "Remove Audio"
        case .speedUp: "Speed Up 2×"
        case .mergePDFs: "Merge PDFs"
        case .shelf: "Add to Shelf"
        case .zip: "Compress to Zip"
        case .copyPath: "Copy Path"
        case .convert(let f): "Convert to \(f.title)"
        default: title
        }
    }

    var symbol: String {
        switch self {
        case .compress: "arrow.down.right.and.arrow.up.left"
        case .downscale: "arrow.down.forward.and.arrow.up.backward.square"
        case .convertImage, .toMP4: "arrow.triangle.2.circlepath"
        case .convert(let f): f.symbol
        case .removeBackground: "person.crop.rectangle"
        case .ocr: "text.viewfinder"
        case .toGIF: "photo.stack"
        case .mute: "speaker.slash"
        case .speedUp: "forward"
        case .mergePDFs: "doc.on.doc"
        case .shelf: "tray.and.arrow.down"
        case .airDrop: "airplayaudio"
        case .zip: "doc.zipper"
        case .copyPath: "link"
        case .preset(let p): p.symbol
        }
    }
}

enum FileKind: String, CaseIterable {
    case image, video, pdf, audio, document, other
    var title: String {
        switch self {
        case .image: "Images"; case .video: "Videos"; case .pdf: "PDFs"; case .audio: "Audio"
        case .document: "Text documents"; case .other: "Other files & mixed"
        }
    }
}

enum FileActionCatalog {
    static func kind(of url: URL) -> FileKind {
        guard let t = UTType(filenameExtension: url.pathExtension) else { return .other }
        if t.conforms(to: .image) { return .image }
        if t.conforms(to: .movie) || t.conforms(to: .video) { return .video }
        if t.conforms(to: .pdf) { return .pdf }
        if t.conforms(to: .audio) { return .audio }
        if t.conforms(to: .rtf) || t.conforms(to: .plainText) || t.conforms(to: .html)
            || ["doc", "docx", "odt", "rtfd", "md"].contains(url.pathExtension.lowercased()) { return .document }
        return .other
    }

    /// Zones for Shake-to-Act, by file type (competitor-research.md). Max 6 bubbles on screen.
    /// Every action that can ever appear for a kind (Settings → Shake-to-Act lists these).
    static func allActions(for kind: FileKind) -> [FileAction] {
        switch kind {
        case .image: [.compress, .convert(.jpg), .convert(.png), .downscale(0.5), .removeBackground, .ocr,
                      .convert(.webp), .convert(.heic), .convert(.pdf), .shelf, .airDrop, .copyPath]
        case .video: [.compress, .convert(.mp4), .convert(.gif), .mute, .speedUp, .convert(.m4a), .convert(.mov), .shelf, .airDrop]
        case .pdf: [.compress, .convert(.png), .convert(.jpg), .mergePDFs, .ocr, .convert(.txt), .shelf, .airDrop, .zip]
        case .audio: [.convert(.m4a), .convert(.wav), .shelf, .airDrop, .zip]
        case .document: [.convert(.pdf), .convert(.docx), .convert(.txt), .convert(.rtf), .convert(.html), .shelf, .airDrop, .zip]
        case .other: [.shelf, .airDrop, .zip, .copyPath]
        }
    }

    /// Bubbles for a drag: the user's enabled actions for that file type, in order, max 6.
    static func actions(for urls: [URL], disabled: Set<String>, presets: [CompressionPreset] = []) -> [FileAction] {
        let kinds = Set(urls.map(kind))
        let kind: FileKind = kinds.count == 1 ? kinds.first! : .other
        var list = allActions(for: kind).filter { a in
            !disabled.contains("\(kind)/\(a.id)") && (a != .mergePDFs || urls.count > 1) && useful(a, for: urls)
        }
        // Pro presets sit right after Compress (or first, if Compress is hidden).
        let extra = presets.filter { $0.showInShake && $0.handles(kind) }.map(FileAction.preset)
        let at = list.firstIndex(of: .compress).map { $0 + 1 } ?? 0
        list.insert(contentsOf: extra, at: at)
        return Array(list.prefix(Tokens.Size.lensMaxOnScreen))
    }

    static func actions(for urls: [URL]) -> [FileAction] {
        let kinds = Set(urls.map(kind))
        let list: [FileAction]
        if kinds == [.image] {
            list = [.compress, .downscale(0.5), .convertImage(.webp), .removeBackground, .ocr, .shelf]
        } else if kinds == [.video] {
            list = [.compress, .toMP4, .toGIF, .mute, .speedUp, .shelf]
        } else if kinds == [.pdf] {
            list = urls.count > 1 ? [.compress, .mergePDFs, .ocr, .shelf, .airDrop]
                                  : [.compress, .ocr, .shelf, .airDrop]
        } else {
            list = [.shelf, .airDrop, .zip, .copyPath]
        }
        return Array(list.prefix(Tokens.Size.lensMaxOnScreen))
    }

    /// Hides conversions that would do nothing (PNG → PNG) or that this Mac can't write.
    private static func useful(_ a: FileAction, for urls: [URL]) -> Bool {
        guard case .convert(let f) = a else { return true }
        return f.isAvailable && !urls.allSatisfy { ConvertFormat.of($0) == f }
    }

    /// The notch drop mode's single "Convert" zone. Photos (HEIC/PNG…) → JPG; JPG → PNG.
    static func defaultConvert(for urls: [URL]) -> FileAction {
        switch urls.first.map(kind) {
        case .image: urls.allSatisfy({ ConvertFormat.of($0) == .jpg }) ? .convert(.png) : .convert(.jpg)
        case .video: .convert(.mp4)
        case .pdf: .convert(.png)
        default: .zip
        }
    }

    /// Formats offered by "Convert to…" for a set of files (mixed kinds → common ones only).
    static func convertTargets(for urls: [URL]) -> [ConvertFormat] {
        let kinds = Set(urls.map(kind))
        guard let first = kinds.first else { return [] }
        let common = kinds.dropFirst().reduce(ConvertFormat.targets(for: first)) { acc, k in
            acc.filter(ConvertFormat.targets(for: k).contains)
        }
        // Never offer the format every file already is (PNG → PNG), or one this Mac can't write.
        return common.filter { f in f.isAvailable && !urls.allSatisfy { ConvertFormat.of($0) == f } }
    }
}

/// Executes FileActions. Outputs land in the shelf with before → after size; a toast says what happened.
@MainActor
final class FileActionRunner {
    weak var env: AppEnvironment?
    private let compression: CompressionService

    init(compression: CompressionService) { self.compression = compression }

    func run(_ action: FileAction, on urls: [URL], options: ActionOptions) {
        guard let env, !urls.isEmpty else { return }
        Haptics.actionCommitted(enabled: env.settings.hapticsEnabled)

        // Files already in the target format are skipped instead of being re-saved as a copy.
        var urls = urls
        if case .convert(let f) = action {
            let before = urls.count
            urls.removeAll { ConvertFormat.of($0) == f }
            if urls.isEmpty { env.showToast("Already \(f.title)"); return }
            if urls.count < before { env.showToast("Skipped \(before - urls.count) already \(f.title)") }
        }

        switch action {
        case .shelf: env.shelf.add(urls); return
        case .airDrop: env.shelf.airDrop(urls); return
        case .copyPath:
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(urls.map(\.path).joined(separator: "\n"), forType: .string)
            env.showToast("Path copied"); return
        case .mergePDFs:
            runBatch(urls, label: "Merged") { _, p in try await PDFCompressor.merge(urls, progress: p) }
            return
        case .zip:
            runBatch(urls, label: "Zipped") { _, _ in try await Zipper.zip(urls) }
            return
        case .convert(.pdf) where urls.count > 1 && urls.allSatisfy({ FileActionCatalog.kind(of: $0) == .image }):
            // Several images → ONE PDF, a page each, in the order dropped.
            runBatch(urls, label: "Combined into PDF") { u, p in try Converter.imagesToPDF(u, progress: p) }
            return
        default: break
        }

        let settings = CompressionSettings(
            quality: options.aggressive ? env.settings.aggressiveQuality : env.settings.jpegQuality,
            maxDimension: options.maxDimension ?? env.settings.maxImageDimension,
            level: options.aggressive ? .smallest : env.settings.compressionLevel)

        let service = compression
        for url in urls {
            let job = compression.begin(url)
            Task {
                let progress: @Sendable (Double) -> Void = { v in Task { @MainActor in job.progress = v } }
                do {
                    let out = try await service.limiter.run {
                        try await Self.perform(action, url: url, settings: settings, service: service, progress: progress)
                    }
                    finish(job, original: url, output: out, action: action)
                } catch {
                    Log.compression.error("\(action.title, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
                    compression.finish(job)
                    env.showToast((error as? ConvertError)?.errorDescription ?? "\(action.title) failed")
                }
            }
        }
    }

    private func runBatch(_ urls: [URL], label: String,
                          _ work: @escaping @Sendable ([URL], @escaping @Sendable (Double) -> Void) async throws -> URL?) {
        guard let first = urls.first else { return }
        let job = compression.begin(first)
        Task {
            let progress: @Sendable (Double) -> Void = { v in Task { @MainActor in job.progress = v } }
            let out = try? await work(urls, progress)
            compression.finish(job)
            if let out { env?.shelf.add([out]); env?.showToast(label) } else { env?.showToast("\(label) failed") }
        }
    }

    private func finish(_ job: CompressionJob, original: URL, output: URL?, action: FileAction) {
        compression.finish(job)
        guard let env else { return }
        let converted: ConvertFormat? = { if case .convert(let f) = action { return f } else { return nil } }()
        guard let output else {
            if let f = converted { env.showToast("Can't convert \(original.pathExtension.uppercased()) to \(f.title)") }
            else { env.showToast(action == .ocr ? "Text copied" : "Already as small as it gets") }
            return
        }
        let before = OutputLocation.size(original), after = OutputLocation.size(output)
        // Before → after sizes only make sense for compression.
        env.shelf.add([output], originalBytes: action.isCompression ? [output: before] : [:])
        if action.isCompression, after < before {
            env.showToast("Saved \((before - after).formattedBytes)")
        } else if let f = converted {
            env.showToast("Converted to \(f.title)")
        } else {
            env.showToast(action.title + " done")
        }
    }

    nonisolated static func perform(_ action: FileAction, url: URL, settings: CompressionSettings,
                                            service: CompressionService,
                                            progress: @escaping @Sendable (Double) -> Void) async throws -> URL? {
        switch action {
        case .compress: return try await service.compress(url, settings: settings, progress: progress)
        case .downscale(let f): return try await ImageCompressor.downscale(url, factor: f, progress: progress)
        case .convertImage(let fmt):
            return try await ImageCompressor.convert(url, to: fmt, quality: settings.quality,
                                                     maxDimension: Int.max / 2, onlyIfSmaller: false, suffix: "",
                                                     progress: progress)
        case .removeBackground: return try await VisionTools.removeBackground(url)
        case .ocr: try await VisionTools.recognizeTextToClipboard(url); return nil
        case .toMP4: return try await VideoCompressor.toMP4(url, progress: progress)
        case .toGIF: return try await VideoCompressor.toGIF(url, progress: progress)
        case .mute: return try await VideoCompressor.mute(url, progress: progress)
        case .speedUp: return try await VideoCompressor.speedUp(url, factor: 2, progress: progress)
        case .convert(let f): return try await Converter.convert(url, to: f, progress: progress)
        case .preset(let p): return try await PresetRunner.run(p, url: url, progress: progress)
        case .mergePDFs, .shelf, .airDrop, .zip, .copyPath: return nil
        }
    }
}

/// On-device Vision: no models shipped, no network.
enum VisionTools {
    static func recognizeTextToClipboard(_ url: URL) async throws {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        try VNImageRequestHandler(url: url).perform([request])
        let text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
        await MainActor.run {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
    }

    /// Subject cut-out → transparent PNG (macOS 14 foreground instance mask).
    static func removeBackground(_ url: URL) async throws -> URL? {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(url: url)
        try handler.perform([request])
        guard let result = request.results?.first else { return nil }
        let buffer = try result.generateMaskedImage(ofInstances: result.allInstances, from: handler, croppedToInstancesExtent: false)
        let ci = CIImage(cvPixelBuffer: buffer)
        let out = OutputLocation.sibling(of: url, suffix: "-cutout", ext: "png")
        let ctx = CIContext()
        try ctx.writePNGRepresentation(of: ci, to: out, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        return out
    }
}

enum Zipper {
    /// `ditto` is on every Mac and keeps resource forks/metadata like Finder's Compress.
    static func zip(_ urls: [URL]) async throws -> URL? {
        guard let first = urls.first else { return nil }
        let out = OutputLocation.sibling(of: first, suffix: urls.count > 1 ? "-archive" : "", ext: "zip")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        if urls.count == 1 {
            p.arguments = ["-c", "-k", "--sequesterRsrc", "--keepParent", first.path, out.path]
        } else {
            // Stage into a temp folder so the archive has one root.
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
            for u in urls { try FileManager.default.copyItem(at: u, to: tmp.appendingPathComponent(u.lastPathComponent)) }
            p.arguments = ["-c", "-k", "--sequesterRsrc", tmp.path, out.path]
        }
        try p.run()
        p.waitUntilExit()
        return p.terminationStatus == 0 ? out : nil
    }
}

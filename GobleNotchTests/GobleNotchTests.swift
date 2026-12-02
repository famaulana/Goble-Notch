import ImageIO
import XCTest
@testable import GobleNotch

final class ShakeDetectorTests: XCTestCase {
    private let config = ShakeDetector.Config(reversals: 3, minLeg: 40, window: 0.6)

    func testFastShakeTriggers() {
        var d = ShakeDetector(config: config)
        let xs: [CGFloat] = [0, 50, 0, 50, 0, 50]
        var fired = false
        for (i, x) in xs.enumerated() { fired = fired || d.feed(x: x, time: Double(i) * 0.08) }
        XCTAssertTrue(fired)
    }

    func testSlowWiggleDoesNotTrigger() {
        var d = ShakeDetector(config: config)
        let xs: [CGFloat] = [0, 50, 0, 50, 0, 50]
        var fired = false
        for (i, x) in xs.enumerated() { fired = fired || d.feed(x: x, time: Double(i) * 0.5) }
        XCTAssertFalse(fired)
    }

    func testSmallJitterIgnored() {
        var d = ShakeDetector(config: config)
        var fired = false
        for i in 0..<40 { fired = fired || d.feed(x: i.isMultiple(of: 2) ? 0 : 15, time: Double(i) * 0.02) }
        XCTAssertFalse(fired)
    }

    func testStraightDragNeverTriggers() {
        var d = ShakeDetector(config: config)
        var fired = false
        for i in 0..<100 { fired = fired || d.feed(x: CGFloat(i) * 10, time: Double(i) * 0.01) }
        XCTAssertFalse(fired)
    }

    func testSensitivityMapping() {
        XCTAssertEqual(ShakeDetector.Config.from(sensitivity: 0).reversals, 4)
        XCTAssertEqual(ShakeDetector.Config.from(sensitivity: 1).reversals, 3)
        XCTAssertLessThan(ShakeDetector.Config.from(sensitivity: 1).minLeg, ShakeDetector.Config.from(sensitivity: 0).minLeg)
    }
}

final class FileActionCatalogTests: XCTestCase {
    func testImageActions() {
        let a = FileActionCatalog.actions(for: [URL(fileURLWithPath: "/tmp/a.heic")])
        XCTAssertEqual(a.first, .compress)
        XCTAssertTrue(a.contains(.ocr))
        XCTAssertLessThanOrEqual(a.count, 6)
    }

    func testMultiplePDFsOfferMerge() {
        let a = FileActionCatalog.actions(for: [URL(fileURLWithPath: "/tmp/a.pdf"), URL(fileURLWithPath: "/tmp/b.pdf")])
        XCTAssertTrue(a.contains(.mergePDFs))
    }

    func testMixedFallsBackToGeneric() {
        let a = FileActionCatalog.actions(for: [URL(fileURLWithPath: "/tmp/a.png"), URL(fileURLWithPath: "/tmp/b.mov")])
        XCTAssertEqual(a, [.shelf, .airDrop, .zip, .copyPath])
    }
}

final class OutputLocationTests: XCTestCase {
    func testNeverReturnsOriginal() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let original = dir.appendingPathComponent("photo.jpg")
        try Data([1]).write(to: original)
        XCTAssertNotEqual(OutputLocation.sibling(of: original, suffix: "", ext: "jpg"), original)
        XCTAssertEqual(OutputLocation.sibling(of: original, suffix: "-min", ext: "jpg").lastPathComponent, "photo-min.jpg")
    }
}

final class EarPriorityTests: XCTestCase {
    func testOrder() {
        XCTAssertGreaterThan(EarPriority.compression, .music)
        XCTAssertGreaterThan(EarPriority.music, .timer)
        XCTAssertGreaterThan(EarPriority.timer, .meeting)
        XCTAssertGreaterThan(EarPriority.meeting, .shelf)
        XCTAssertGreaterThan(EarPriority.shelf, .idle)
    }
}

final class FocusTimerFormatTests: XCTestCase {
    func testFormat() {
        XCTAssertEqual(FocusTimer.format(25 * 60), "25m")
        XCTAssertEqual(FocusTimer.format(61), "2m")
        XCTAssertEqual(FocusTimer.format(42), "42s")
    }
}

final class SmartImageTests: XCTestCase {
    private func gradient(_ w: Int, _ h: Int) -> RGBA {
        var d = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h { for x in 0..<w {
            let o = (y * w + x) * 4
            d[o] = UInt8(x * 255 / max(1, w - 1)); d[o + 1] = UInt8(y * 255 / max(1, h - 1)); d[o + 2] = 128
        } }
        return RGBA(width: w, height: h, data: d)
    }

    func testSSIMIdenticalIsOne() {
        let img = gradient(64, 64)
        XCTAssertEqual(SmartImage.ssim(img, img), 1, accuracy: 0.0001)
    }

    func testPaletteHasAtMost256Colors() {
        let p = Quantizer.palette(from: gradient(128, 128), colors: 256)
        XCTAssertLessThanOrEqual(p.count, 256)
        XCTAssertGreaterThan(p.count, 16)
    }

    func testIndexedPNGRoundTrips() throws {
        let img = gradient(40, 30)
        let palette = Quantizer.palette(from: img, colors: 256)
        let idx = Quantizer.map(img, palette: palette, dither: true)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        try PNGWriter.writeIndexed(width: 40, height: 30, palette: palette, indices: idx, to: url)
        let src = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let decoded = try XCTUnwrap(CGImageSourceCreateImageAtIndex(src, 0, nil))
        XCTAssertEqual(decoded.width, 40)
        XCTAssertEqual(decoded.height, 30)
        XCTAssertGreaterThan(SmartImage.ssim(img, try XCTUnwrap(RGBA(decoded))), 0.95)
    }
}

final class ConverterTests: XCTestCase {
    func testSourceFormatAliases() {
        XCTAssertEqual(ConvertFormat.of(URL(fileURLWithPath: "/a/IMG_1.HEIC")), .heic)
        XCTAssertEqual(ConvertFormat.of(URL(fileURLWithPath: "/a/b.jpeg")), .jpg)
        XCTAssertEqual(ConvertFormat.of(URL(fileURLWithPath: "/a/b.tif")), .tiff)
    }

    func testNoSameFormatTarget() {
        let png = [URL(fileURLWithPath: "/a/shot.png")]
        XCTAssertFalse(FileActionCatalog.convertTargets(for: png).contains(.png))
        XCTAssertTrue(FileActionCatalog.convertTargets(for: png).contains(.jpg))
        let heic = [URL(fileURLWithPath: "/a/IMG_1.heic")]
        XCTAssertFalse(FileActionCatalog.convertTargets(for: heic).contains(.heic))
        XCTAssertEqual(FileActionCatalog.defaultConvert(for: heic), .convert(.jpg))
        XCTAssertEqual(FileActionCatalog.defaultConvert(for: [URL(fileURLWithPath: "/a/b.jpg")]), .convert(.png))
    }

    func testPNGToJPGRoundTrip() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let src = dir.appendingPathComponent("t.png")
        let ctx = CGContext(data: nil, width: 20, height: 10, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 0.5)); ctx.fill(CGRect(x: 0, y: 0, width: 20, height: 10))
        let d = CGImageDestinationCreateWithURL(src as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(d, ctx.makeImage()!, nil); XCTAssertTrue(CGImageDestinationFinalize(d))

        let converted = try await Converter.convert(src, to: .jpg) { _ in }
        let out = try XCTUnwrap(converted)
        XCTAssertEqual(out.pathExtension, "jpg")
        let img = try XCTUnwrap(CGImageSourceCreateWithURL(out as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        XCTAssertEqual(img.width, 20)
        // No leftover temp files next to the output.
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertFalse(names.contains { $0.hasPrefix(".goble-") })
    }
}

final class ReliabilityTests: XCTestCase {
    func testVersionCompare() {
        XCTAssertTrue(UpdateChecker.isNewer("1.0.1", than: "1.0.0"))
        XCTAssertTrue(UpdateChecker.isNewer("1.10.0", than: "1.9.9"))
        XCTAssertFalse(UpdateChecker.isNewer("1.0", than: "1.0.0"))
        XCTAssertFalse(UpdateChecker.isNewer("0.9.9", than: "1.0.0"))
    }

    @MainActor func testClipboardImageLimitsAreSane() {
        XCTAssertLessThanOrEqual(ClipboardHistory.maxImages, 50)
        XCTAssertLessThanOrEqual(ClipboardHistory.maxImageDiskBytes, 500_000_000)
    }
}

// MARK: - Goble Pro

final class ProTests: XCTestCase {
    func testLRCParsingHandlesMultipleStampsAndSorts() {
        let lines = LyricsService.parseLRC("[00:12.50]Second\n[00:01.00][00:20.00]Chorus\nno stamp\n[ar:Artist]")
        XCTAssertEqual(lines.map(\.text), ["Chorus", "Second", "Chorus"])
        XCTAssertEqual(lines.first?.time ?? -1, 1, accuracy: 0.001)
    }

    func testLyricsIndexFindsCurrentLine() {
        let lines = [LyricLine(time: 1, text: "a"), LyricLine(time: 5, text: "b"), LyricLine(time: 9, text: "c")]
        XCTAssertNil(LyricsService.index(in: lines, at: 0.5))
        XCTAssertEqual(LyricsService.index(in: lines, at: 5), 1)
        XCTAssertEqual(LyricsService.index(in: lines, at: 100), 2)
    }

    func testPresetBubblesSitAfterCompressAndRespectKinds() {
        let presets = CompressionPreset.builtIns
        let image = FileActionCatalog.actions(for: [URL(fileURLWithPath: "/tmp/a.png")], disabled: [], presets: presets)
        XCTAssertEqual(image.first, .compress)
        XCTAssertEqual(image[1].title, "Under 10 MB")
        XCTAssertLessThanOrEqual(image.count, Tokens.Size.lensMaxOnScreen)
        let audio = FileActionCatalog.actions(for: [URL(fileURLWithPath: "/tmp/a.m4a")], disabled: [], presets: presets)
        XCTAssertFalse(audio.contains { if case .preset = $0 { return true } else { return false } })
    }

    func testPresetSuffixIsFilenameSafe() {
        XCTAssertEqual(CompressionPreset(name: "Under 10 MB").suffix, "-under-10-mb")
        XCTAssertEqual(CompressionPreset(name: "Instagram / Reels!").suffix, "-instagram-reels")
    }

    func testForgedLicenceIsRejected() {
        XCTAssertNil(ProStore.verify("eyJwbGFuIjoicHJvIn0.AAAA"))
        XCTAssertNil(ProStore.verify("not-a-token"))
    }
}

final class AgentDescribeTests: XCTestCase {
    @MainActor func testPlainWordsForCommonTools() {
        XCTAssertEqual(AgentHub.describe(tool: "Bash", input: ["command": "ls -la"]).action, "run a command")
        XCTAssertEqual(AgentHub.describe(tool: "Bash", input: ["command": "ls -la"]).detail, "ls -la")
        XCTAssertEqual(AgentHub.describe(tool: "Write", input: ["file_path": "/tmp/a.txt"]).action, "create a file")
        XCTAssertEqual(AgentHub.describe(tool: "mcp__github__create_issue", input: [:]).action, "use create issue (github)")
    }
}

final class NotificationMirrorTests: XCTestCase {
    func testParsesNotificationCenterRecord() throws {
        let record: [String: Any] = ["app": "com.tinyspeck.slackmacgap",
                                     "req": ["titl": "Dina", "subt": "#design", "body": "New mockups are up"]]
        let data = try PropertyListSerialization.data(fromPropertyList: record, format: .binary, options: 0)
        let n = NotificationMirror.parse(id: 7, bundle: "", data: data, date: .now)
        XCTAssertEqual(n.id, 7)
        XCTAssertEqual(n.bundleID, "com.tinyspeck.slackmacgap")
        XCTAssertEqual(n.title, "Dina")
        XCTAssertEqual(n.subtitle, "#design")
        XCTAssertEqual(n.body, "New mockups are up")
    }

    func testUnreadableDatabaseIsReportedAsNoAccess() {
        XCTAssertNil(NotificationMirror.maxRecordID(at: "/nonexistent/db"))
        XCTAssertTrue(NotificationMirror.records(at: "/nonexistent/db", after: 0).isEmpty)
    }
}

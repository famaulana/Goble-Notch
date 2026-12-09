import CryptoKit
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

// MARK: - Goble Pro licence: exp, renewal, grace (test keypair made here, injected clock)

private final class MemoryStore: ProSecureStore {
    var values: [String: String] = [:]
    func read(_ account: String) -> String? { values[account] }
    var failWrites = false
    @discardableResult func write(_ value: String, for account: String) -> Bool {
        guard !failWrites else { return false }
        values[account] = value
        return true
    }
    func delete(_ account: String) { values[account] = nil }
}

/// Scripted licence server: hands out replies in order and records calls.
private final class FakeServer: @unchecked Sendable {
    private let lock = NSLock()
    private var replies: [Result<LicenseReply, Error>] = []
    private(set) var calls: [(path: String, body: [String: String])] = []

    func enqueue(_ r: Result<LicenseReply, Error>) { lock.withLock { replies.append(r) } }
    var callCount: Int { lock.withLock { calls.count } }

    var transport: LicenseTransport {
        { [self] path, body in
            let next: Result<LicenseReply, Error> = lock.withLock {
                calls.append((path, body))
                return replies.isEmpty ? .failure(URLError(.notConnectedToInternet)) : replies.removeFirst()
            }
            return try next.get()
        }
    }
}

final class ProLicenceTests: XCTestCase {
    private let signer = Curve25519.Signing.PrivateKey()
    private var publicKey: String { signer.publicKey.rawRepresentation.base64EncodedString() }
    private let device = String(repeating: "a", count: 32)
    private let day: TimeInterval = 86_400
    private let issued = Date(timeIntervalSince1970: 1_800_000_000)

    private func token(issued: Date, exp: Date?, device: String? = nil, plan: String = "pro") throws -> String {
        var payload: [String: Any] = ["v": 2, "plan": plan, "email": "a@b.co", "seats": 2, "device": device ?? self.device,
                                      "provider": "goble", "instance": "gb_1", "keyHint": "ABCD",
                                      "issued": Int(issued.timeIntervalSince1970)]
        if let exp { payload["exp"] = Int(exp.timeIntervalSince1970) }
        let bytes = try JSONSerialization.data(withJSONObject: payload)
        let sig = try signer.signature(for: bytes)
        return "\(bytes.base64URL).\(sig.base64URL)"
    }

    @MainActor private func store(token: String?, at now: @escaping () -> Date, server: FakeServer, storage: MemoryStore = MemoryStore()) -> (ProStore, MemoryStore) {
        if let token { storage.write(token, for: "license") }
        let pro = ProStore(now: now, storage: storage, transport: server.transport, publicKey: publicKey, device: device,
                           registerAsCurrent: false, licensingEnabled: true)
        return (pro, storage)
    }

    /// ProStore.everythingFree: every feature is on, and the default store reads nothing and never calls the server.
    @MainActor func testEverythingFreeUnlocksAllWithoutLicensing() async throws {
        try XCTSkipUnless(ProStore.everythingFree)
        let server = FakeServer()
        let storage = MemoryStore()
        storage.write(try token(issued: issued, exp: issued + 30 * day), for: "license")
        let pro = ProStore(now: { self.issued + 26 * self.day }, storage: storage, transport: server.transport,
                           publicKey: publicKey, device: device, registerAsCurrent: false)
        XCTAssertFalse(pro.licensingEnabled)
        XCTAssertTrue(pro.isPro)
        XCTAssertTrue(pro.isSupporter)
        XCTAssertTrue(ProFeature.allCases.allSatisfy(pro.has))
        XCTAssertNil(pro.license, "no Keychain read")
        XCTAssertFalse(pro.canStartTrial)
        pro.startTrial()
        XCTAssertNil(storage.read("trialStart"))
        XCTAssertFalse(pro.consumeTrialEndedNotice())
        await pro.refreshIfNeeded()
        await pro.activate(key: "GOBLE-AAAA-BBBB-CCCC-DDDD")
        await pro.resend(email: "a@b.co")
        await pro.requestReset(key: "GOBLE-AAAA-BBBB-CCCC-DDDD")
        await pro.reset(key: "GOBLE-AAAA-BBBB-CCCC-DDDD", code: "1234")
        XCTAssertEqual(server.callCount, 0)
        do {
            _ = try await ProStore.livePost("refresh", ["token": "x"])
            XCTFail("live client must not go online")
        } catch {}
    }

    func testTokenWithExpVerifiesAndDecodes() throws {
        let t = try token(issued: issued, exp: issued + 30 * day, plan: "supporter")
        let lic = try XCTUnwrap(ProStore.verify(t, publicKey: publicKey, device: device))
        XCTAssertEqual(lic.exp, issued + 30 * day)
        XCTAssertEqual(lic.v, 2)
        XCTAssertTrue(lic.isSupporter)
        XCTAssertNil(ProStore.verify(t, publicKey: publicKey, device: String(repeating: "b", count: 32)), "other Mac")
        let otherKey = Curve25519.Signing.PrivateKey().publicKey.rawRepresentation.base64EncodedString()
        XCTAssertNil(ProStore.verify(t, publicKey: otherKey, device: device), "other signer")
        XCTAssertNil(ProStore.verify(t, publicKey: ProStore.publicKeyBase64, device: device), "placeholder key verifies nothing")
    }

    func testFreshnessBoundaries() throws {
        let lic = try XCTUnwrap(ProStore.verify(try token(issued: issued, exp: issued + 30 * day), publicKey: publicKey, device: device))
        XCTAssertEqual(lic.freshness(at: issued + 1 * day), .fresh)
        XCTAssertEqual(lic.freshness(at: issued + 23.5 * day), .renewSoon)
        XCTAssertEqual(lic.freshness(at: issued + 31 * day), .grace)
        XCTAssertEqual(lic.freshness(at: issued + 43.9 * day), .grace)
        XCTAssertEqual(lic.freshness(at: issued + 44.1 * day), .lapsed)
    }

    func testTokenWithoutExpCountsAs30DaysFromIssue() throws {
        let lic = try XCTUnwrap(ProStore.verify(try token(issued: issued, exp: nil), publicKey: publicKey, device: device))
        XCTAssertNil(lic.exp)
        XCTAssertEqual(lic.expires, issued + 30 * day)
        XCTAssertEqual(lic.freshness(at: issued + 25 * day), .renewSoon)
    }

    @MainActor func testFreshLicenceDoesNotCallHome() async throws {
        let server = FakeServer()
        let (pro, _) = store(token: try token(issued: issued, exp: issued + 30 * day), at: { self.issued + 2 * self.day }, server: server)
        XCTAssertNotNil(pro.license)
        let changed = await pro.refreshIfNeeded()
        XCTAssertFalse(changed)
        XCTAssertEqual(server.callCount, 0)
    }

    @MainActor func testRenewsInLastWeekAndReplacesToken() async throws {
        let server = FakeServer()
        let renewed = try token(issued: issued + 25 * day, exp: issued + 55 * day)
        server.enqueue(.success(LicenseReply(status: 200, token: renewed)))
        let (pro, storage) = store(token: try token(issued: issued, exp: issued + 30 * day), at: { self.issued + 25 * self.day }, server: server)
        await pro.refreshIfNeeded()
        XCTAssertEqual(server.calls.first?.path, "refresh")
        XCTAssertEqual(storage.read("license"), renewed)
        XCTAssertEqual(pro.license?.exp, issued + 55 * day)
        // At most once a day.
        await pro.refreshIfNeeded()
        XCTAssertEqual(server.callCount, 1)
    }

    @MainActor func testOfflineKeepsProThroughGraceThenDrops() async throws {
        var now = issued + 35 * day
        let server = FakeServer()
        let (pro, storage) = store(token: try token(issued: issued, exp: issued + 30 * day), at: { now }, server: server)
        XCTAssertNotNil(pro.license, "past exp but inside the 14-day grace")
        await pro.refreshIfNeeded()                                   // offline
        XCTAssertNotNil(pro.license)
        XCTAssertNotNil(storage.read("license"))

        now = issued + 45 * day                                       // grace over, still offline
        let changed = await pro.refreshIfNeeded()
        XCTAssertTrue(changed)
        XCTAssertNil(pro.license)
        XCTAssertNotNil(storage.read("license"), "token kept so a later renewal can bring Pro back")
        XCTAssertNil(pro.notice)

        now = issued + 46 * day                                       // back online
        server.enqueue(.success(LicenseReply(status: 200, token: try token(issued: now, exp: now + 30 * day))))
        let back = await pro.refreshIfNeeded()
        XCTAssertTrue(back)
        XCTAssertNotNil(pro.license)
    }

    @MainActor func testLapsedLicenceIsOffAtLaunch() throws {
        let (pro, _) = store(token: try token(issued: issued, exp: issued + 30 * day), at: { self.issued + 50 * self.day }, server: FakeServer())
        XCTAssertNil(pro.license)
    }

    @MainActor func testServerErrorsKeepTheLicence() async throws {
        var now = issued + 28 * day
        let server = FakeServer()
        server.enqueue(.success(LicenseReply(status: 502, error: "upstream_error")))
        server.enqueue(.success(LicenseReply(status: 429, error: "rate_limited")))
        let (pro, storage) = store(token: try token(issued: issued, exp: issued + 30 * day), at: { now }, server: server)
        await pro.refreshIfNeeded()
        now += day + 1
        await pro.refreshIfNeeded()
        XCTAssertEqual(server.callCount, 2)
        XCTAssertNotNil(pro.license)
        XCTAssertNotNil(storage.read("license"))
    }

    @MainActor func testRevokedRemovesLicenceWithNotice() async throws {
        let server = FakeServer()
        server.enqueue(.success(LicenseReply(status: 403, error: "revoked", message: "This licence was refunded or revoked.")))
        let (pro, storage) = store(token: try token(issued: issued, exp: issued + 30 * day), at: { self.issued + 26 * self.day }, server: server)
        let changed = await pro.refreshIfNeeded()
        XCTAssertTrue(changed)
        XCTAssertNil(pro.license)
        XCTAssertNil(storage.read("license"))
        XCTAssertTrue(pro.notice?.contains("refunded") == true)
    }

    @MainActor func testSeatsFullOffersResetAndDeactivateFailureExplains() async throws {
        let server = FakeServer()
        server.enqueue(.success(LicenseReply(status: 409, error: "seats_full")))
        let (pro, _) = store(token: nil, at: { self.issued }, server: server)
        await pro.activate(key: "GOBLE-AAAA-BBBB-CCCC-DDDD")
        XCTAssertTrue(pro.offerReset)
        XCTAssertTrue(pro.lastError?.contains("all its Macs") == true)

        let server2 = FakeServer()                                     // /deactivate unreachable
        let (pro2, storage2) = store(token: try token(issued: issued, exp: issued + 30 * day), at: { self.issued }, server: server2)
        await pro2.deactivate()
        XCTAssertNil(pro2.license)
        XCTAssertNil(storage2.read("license"))
        XCTAssertTrue(pro2.notice?.contains("Free my Macs") == true)
    }

    @MainActor func testOfflineAttemptsDontStartTheDailyThrottle() async throws {
        var now = issued + 26 * day
        let server = FakeServer()
        let (pro, storage) = store(token: try token(issued: issued, exp: issued + 30 * day), at: { now }, server: server)
        await pro.refreshIfNeeded()                                   // offline
        XCTAssertNil(storage.read("lastRefresh"))
        now += 60
        server.enqueue(.success(LicenseReply(status: 200, token: try token(issued: now, exp: now + 30 * day))))
        await pro.refreshIfNeeded()                                   // retried right away, renewed
        XCTAssertEqual(server.callCount, 2)
        XCTAssertNotNil(storage.read("lastRefresh"))
        XCTAssertEqual(pro.license?.freshness(at: now), .fresh)
    }

    @MainActor func testLapsedLicenceIgnoresDailyThrottle() async throws {
        let server = FakeServer()
        server.enqueue(.success(LicenseReply(status: 502, error: "upstream_error")))
        let storage = MemoryStore()
        storage.write(String((issued + 50 * day).timeIntervalSince1970 - 60), for: "lastRefresh")
        let (pro, _) = store(token: try token(issued: issued, exp: issued + 30 * day), at: { self.issued + 50 * self.day }, server: server, storage: storage)
        await pro.refreshIfNeeded()
        XCTAssertEqual(server.callCount, 1)
        XCTAssertNil(pro.license)
    }

    @MainActor func testKeychainFailureIsReportedOnActivate() async throws {
        let server = FakeServer()
        server.enqueue(.success(LicenseReply(status: 200, token: try token(issued: issued, exp: issued + 30 * day))))
        let storage = MemoryStore()
        storage.failWrites = true
        let (pro, _) = store(token: nil, at: { self.issued }, server: server, storage: storage)
        await pro.activate(key: "GOBLE-AAAA-BBBB-CCCC-DDDD")
        XCTAssertNil(pro.license)
        XCTAssertEqual(pro.lastError, ProStore.keychainError)
    }

    func testErrorCodesMapToMessages() {
        // Server-side key/config trouble must never cost a buyer their licence.
        for code in ["invalid_token", "server_error", "upstream_error", "rate_limited"] {
            XCTAssertFalse(ProStore.rejectingCodes.contains(code), code)
        }
        XCTAssertTrue(ProStore.message(for: LicenseReply(status: 429, error: "rate_limited")).contains("Too many"))
        XCTAssertTrue(ProStore.message(for: LicenseReply(status: 403, error: "revoked")).contains("revoked"))
        XCTAssertEqual(ProStore.message(for: LicenseReply(status: 418, error: "teapot", message: "Short and stout")), "Short and stout")
    }
}

/// Fake network for `LicenseServerList`: a scripted result per server, records which servers were hit.
private final class FakeNetwork: @unchecked Sendable {
    private let lock = NSLock()
    private var results: [URL: Result<LicenseReply, Error>] = [:]
    private(set) var hits: [URL] = []

    func set(_ server: URL, _ r: Result<LicenseReply, Error>) { lock.withLock { results[server] = r } }
    var hitList: [URL] { lock.withLock { hits } }
    func reset() { lock.withLock { hits = [] } }

    var send: LicenseServerList.Send {
        { [self] server, _, _ in
            let r: Result<LicenseReply, Error> = lock.withLock {
                hits.append(server)
                return results[server] ?? .failure(URLError(.notConnectedToInternet))
            }
            return try r.get()
        }
    }
}

final class LicenceServerFallbackTests: XCTestCase {
    private let a = URL(string: "https://licence.example.com")!
    private let b = URL(string: "https://backup.example.workers.dev")!

    func testShipsTwoHttpsServersPrimaryFirst() {
        XCTAssertEqual(ProStore.licenseServers.count, 2)
        XCTAssertEqual(ProStore.licenseServers.first?.host, "licence.famaulana.com")
        XCTAssertTrue(ProStore.licenseServers.allSatisfy { $0.scheme == "https" })
    }

    func testConnectionErrorFallsBackToNextServer() async throws {
        let net = FakeNetwork()
        net.set(a, .failure(URLError(.networkConnectionLost)))
        net.set(b, .success(LicenseReply(status: 200, token: "t")))
        let list = LicenseServerList(servers: [a, b], defaults: nil)
        let reply = try await list.post("activate", ["key": "K"], send: net.send)
        XCTAssertEqual(reply.token, "t")
        XCTAssertEqual(net.hitList, [a, b])
    }

    func testProxyPageAndTimeoutAlsoFallBack() async throws {
        for error in [URLError(.badServerResponse), URLError(.timedOut), URLError(.cannotFindHost), URLError(.secureConnectionFailed)] {
            let net = FakeNetwork()
            net.set(a, .failure(error))
            net.set(b, .success(LicenseReply(status: 200, token: "t")))
            let reply = try await LicenseServerList(servers: [a, b], defaults: nil).post("refresh", [:], send: net.send)
            XCTAssertEqual(reply.token, "t", "\(error.code)")
        }
    }

    func testJSONErrorIsFinalAndNotRetriedElsewhere() async throws {
        for code in ["revoked", "invalid_key", "seats_full", "upstream_error"] {
            let net = FakeNetwork()
            net.set(a, .success(LicenseReply(status: code == "upstream_error" ? 502 : 403, error: code)))
            net.set(b, .success(LicenseReply(status: 200, token: "t")))
            let reply = try await LicenseServerList(servers: [a, b], defaults: nil).post("activate", [:], send: net.send)
            XCTAssertEqual(reply.error, code)
            XCTAssertNil(reply.token)
            XCTAssertEqual(net.hitList, [a], code)
        }
    }

    func testAllServersDownThrows() async {
        let net = FakeNetwork()
        let list = LicenseServerList(servers: [a, b], defaults: nil)
        do {
            _ = try await list.post("activate", [:], send: net.send)
            XCTFail("expected a transport error")
        } catch {
            XCTAssertEqual((error as? URLError)?.code, .notConnectedToInternet)
        }
        XCTAssertEqual(net.hitList, [a, b])
    }

    func testRemembersTheServerThatAnswered() async throws {
        let suite = "goble.tests.licenceServers.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let net = FakeNetwork()
        net.set(a, .failure(URLError(.notConnectedToInternet)))
        net.set(b, .success(LicenseReply(status: 200, token: "t")))
        let list = LicenseServerList(servers: [a, b], defaults: defaults)
        _ = try await list.post("activate", [:], send: net.send)
        XCTAssertEqual(list.order, [b, a])

        // Next request goes to the backup first, and doesn't touch the primary.
        net.reset()
        _ = try await list.post("refresh", [:], send: net.send)
        XCTAssertEqual(net.hitList, [b])

        // Survives a relaunch (UserDefaults).
        XCTAssertEqual(LicenseServerList(servers: [a, b], defaults: defaults).order, [b, a])

        // Backup down later: falls back to the primary and remembers it again.
        net.reset()
        net.set(b, .failure(URLError(.timedOut)))
        net.set(a, .success(LicenseReply(status: 200, token: "t")))
        _ = try await list.post("refresh", [:], send: net.send)
        XCTAssertEqual(net.hitList, [b, a])
        XCTAssertEqual(list.order, [a, b])
    }

    func testForgetsARememberedServerNoLongerListed() throws {
        let suite = "goble.tests.licenceServers.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("https://old.example.com", forKey: LicenseServerList.defaultsKey)
        XCTAssertEqual(LicenseServerList(servers: [a, b], defaults: defaults).order, [a, b])
    }

    func testCancellationIsNotRetried() async {
        let net = FakeNetwork()
        net.set(a, .failure(URLError(.cancelled)))
        net.set(b, .success(LicenseReply(status: 200, token: "t")))
        do {
            _ = try await LicenseServerList(servers: [a, b], defaults: nil).post("activate", [:], send: net.send)
            XCTFail("expected cancellation")
        } catch {}
        XCTAssertEqual(net.hitList, [a])
    }
}

private extension Data {
    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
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

final class FullScreenDetectorTests: XCTestCase {
    private typealias W = FullScreenDetector.WindowInfo
    private typealias S = FullScreenDetector.ScreenInfo
    private let app: pid_t = 500
    private let me: pid_t = 42
    /// 1512×982 notch MacBook (CG coords), notch band 38 pt.
    private let notchScreen = S(id: 1, frame: CGRect(x: 0, y: 0, width: 1512, height: 982), topInset: 38)
    /// External display to the right, no notch, menu bar thickness as inset.
    private let external = S(id: 2, frame: CGRect(x: 1512, y: 0, width: 1920, height: 1080), topInset: 24)

    private func menuBar(_ s: S) -> W { W(pid: 99, layer: 24, bounds: CGRect(x: s.frame.minX, y: s.frame.minY, width: s.frame.width, height: 30)) }

    private func detect(_ windows: [W], _ screens: [S]? = nil,
                        _ environment: FullScreenDetector.Environment = .init()) -> Set<CGDirectDisplayID> {
        FullScreenDetector.fullScreenDisplays(windows: windows, screens: screens ?? [notchScreen, external],
                                              ownPID: me, environment: environment)
    }

    func testNormalWindowNotMatched() {
        XCTAssertEqual(detect([W(pid: app, layer: 0, bounds: CGRect(x: 100, y: 100, width: 800, height: 600))]), [])
    }

    func testExactFullFrameMatched() {
        XCTAssertEqual(detect([W(pid: app, layer: 0, bounds: notchScreen.frame)]), [1])
    }

    func testWindowBelowNotchMatched() {
        let w = W(pid: app, layer: 0, bounds: CGRect(x: 0, y: 38, width: 1512, height: 944))
        XCTAssertEqual(detect([w]), [1])
    }

    func testMaximizedWindowWithMenuBarAndDockNotMatched() {
        let w = W(pid: app, layer: 0, bounds: CGRect(x: 0, y: 38, width: 1512, height: 880))
        XCTAssertEqual(detect([w, menuBar(notchScreen)]), [])
        XCTAssertEqual(detect([w]), [])   // the Dock gap alone rules it out
    }

    func testMaximizedWindowUnderVisibleMenuBarNotMatched() {
        // Hidden Dock: same bounds as a full-screen app below the notch, but the menu bar is up.
        let w = W(pid: app, layer: 0, bounds: CGRect(x: 0, y: 38, width: 1512, height: 944))
        XCTAssertEqual(detect([menuBar(notchScreen), w]), [])
    }

    func testOwnPIDExcluded() {
        XCTAssertEqual(detect([W(pid: me, layer: 0, bounds: notchScreen.frame)]), [])
        // Our own panel in front doesn't hide the app behind it.
        XCTAssertEqual(detect([W(pid: me, layer: 0, bounds: CGRect(x: 400, y: 0, width: 600, height: 300)),
                               W(pid: app, layer: 0, bounds: notchScreen.frame)]), [1])
    }

    func testNonFrontmostAppCoveringWindowMatches() {
        // Movie full screen on one display while the user works in another app elsewhere.
        XCTAssertEqual(detect([W(pid: 777, layer: 0, bounds: CGRect(x: 1600, y: 100, width: 800, height: 600)),
                               W(pid: app, layer: 0, bounds: notchScreen.frame),
                               menuBar(external)]), [1])
    }

    func testWindowOnOtherDisplayDoesNotMatch() {
        XCTAssertEqual(detect([W(pid: app, layer: 0, bounds: external.frame)], [notchScreen]), [])
    }

    func testCoveringWindowBehindAnotherWindowDoesNotMatch() {
        let front = W(pid: 777, layer: 0, bounds: CGRect(x: 100, y: 100, width: 800, height: 600))
        let behind = W(pid: app, layer: 0, bounds: notchScreen.frame)
        XCTAssertEqual(detect([front, behind]), [])
        XCTAssertEqual(detect([behind, front]), [1])
    }

    func testTitleBarParkedAboveScreenIgnored() {
        let titleBar = W(pid: app, layer: 0, bounds: CGRect(x: 0, y: -44, width: 1512, height: 44))
        XCTAssertEqual(detect([titleBar, W(pid: app, layer: 0, bounds: notchScreen.frame)]), [1])
    }

    func testSharedSpacesEvaluatesPrimaryOnly() {
        let shared = FullScreenDetector.Environment(separateSpaces: false, menuBarAlwaysHidden: false)
        XCTAssertEqual(detect([W(pid: app, layer: 0, bounds: external.frame), menuBar(notchScreen)], nil, shared), [])
        XCTAssertEqual(detect([W(pid: app, layer: 0, bounds: notchScreen.frame)], nil, shared), [1])
    }

    func testMenuBarAlwaysHiddenRequiresExactFrame() {
        let autoHide = FullScreenDetector.Environment(separateSpaces: true, menuBarAlwaysHidden: true)
        let belowNotch = W(pid: app, layer: 0, bounds: CGRect(x: 0, y: 38, width: 1512, height: 944))
        XCTAssertEqual(detect([belowNotch], nil, autoHide), [])
        XCTAssertEqual(detect([W(pid: app, layer: 0, bounds: notchScreen.frame)], nil, autoHide), [1])
        // The menu bar window may slide in on hover; in this mode it doesn't veto.
        XCTAssertEqual(detect([menuBar(notchScreen), W(pid: app, layer: 0, bounds: notchScreen.frame)], nil, autoHide), [1])
        // Default mode still accepts the below-notch placement.
        XCTAssertEqual(detect([belowNotch]), [1])
    }

    func testNonZeroLayerExcluded() {
        XCTAssertEqual(detect([W(pid: app, layer: 25, bounds: notchScreen.frame)]), [])
    }

    func testOnlyCoveredScreen() {
        let windows = [W(pid: app, layer: 0, bounds: external.frame), menuBar(notchScreen)]
        XCTAssertEqual(detect(windows), [2])
    }

    func testSecondaryAboveAndLeftOfPrimary() {
        // Secondary sits up-left of the primary: negative CG coordinates.
        let secondary = S(id: 3, frame: CGRect(x: -1920, y: -1080, width: 1920, height: 1080), topInset: 24)
        let w = W(pid: app, layer: 0, bounds: secondary.frame)
        XCTAssertEqual(detect([w, menuBar(notchScreen)], [notchScreen, secondary]), [3])
    }

    func testOnePointTolerance() {
        let near = W(pid: app, layer: 0, bounds: CGRect(x: 0.5, y: 0, width: 1512, height: 982.5))
        XCTAssertEqual(detect([near]), [1])
        let off = W(pid: app, layer: 0, bounds: CGRect(x: 2, y: 0, width: 1510, height: 982))
        XCTAssertEqual(detect([off]), [])
        let tooLow = W(pid: app, layer: 0, bounds: CGRect(x: 0, y: 40, width: 1512, height: 942))
        XCTAssertEqual(detect([tooLow]), [])
    }

    func testMenuBarOnOtherScreenDoesNotBlock() {
        let windows = [W(pid: app, layer: 0, bounds: notchScreen.frame), menuBar(external)]
        XCTAssertEqual(detect(windows), [1])
    }

    func testTransitions() {
        let t = FullScreenDetector.transitions(from: [1, 2], to: [2, 3])
        XCTAssertEqual(t.hide, [3])
        XCTAssertEqual(t.show, [1])
        let none = FullScreenDetector.transitions(from: [1], to: [1])
        XCTAssertTrue(none.hide.isEmpty && none.show.isEmpty)
    }
}

final class DemoModeTests: XCTestCase {
    /// The test host is launched without -GobleDemo: demo mode must be off.
    func testDemoModeIsOffByDefault() {
        XCTAssertFalse(DemoMode.isEnabled)
    }

    func testOnlyTheLaunchArgumentTurnsItOn() {
        XCTAssertFalse(DemoMode.isEnabled(in: [:]))
        XCTAssertFalse(DemoMode.isEnabled(in: ["GobleDemo": "NO"]))
        XCTAssertFalse(DemoMode.isEnabled(in: ["GobleDemo": "maybe"]))
        XCTAssertFalse(DemoMode.isEnabled(in: ["OtherFlag": "YES"]))
        XCTAssertTrue(DemoMode.isEnabled(in: ["GobleDemo": "YES"]))
        XCTAssertTrue(DemoMode.isEnabled(in: ["GobleDemo": "true"]))
        XCTAssertTrue(DemoMode.isEnabled(in: ["GobleDemo": true]))
    }

    @MainActor
    func testDemoDataIsNotEmpty() {
        XCTAssertFalse(DemoData.tracks.isEmpty)
        for track in DemoData.tracks {
            guard case .synced(let lines) = DemoData.lyrics(for: track.title) else { return XCTFail("no lyrics for \(track.title)") }
            XCTAssertFalse(lines.isEmpty)
            XCTAssertLessThan(lines.last!.time, track.duration, "lyrics run past the end of \(track.title)")
        }
        let day = DemoData.calendar()
        XCTAssertEqual(day.week.count, 7)
        XCTAssertFalse(day.eventsByDay.isEmpty)
        XCTAssertFalse(day.reminders.isEmpty)
        // DemoData.clipboard() and shelfFiles look in ~/Desktop/Goble Demo: not called here, so the
        // test host never triggers the Desktop-folder privacy prompt.
        XCTAssertFalse(DemoData.notificationSequence().isEmpty)
        XCTAssertFalse(DemoData.olderNotifications().isEmpty)
        XCTAssertFalse(DemoData.agentSessions().isEmpty)
        XCTAssertFalse(DemoData.agentSteps.isEmpty)
        XCTAssertFalse(DemoData.quickNote.isEmpty)
    }
}

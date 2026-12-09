// Renders the dummy media for the marketing demo with system frameworks only
// (CoreGraphics, ImageIO, AVFoundation, AppKit). Called by make-demo-files.sh:
//
//   swift scripts/demo/render-demo-media.swift <output-dir>
//
// Every file is drawn from a fixed seed, so a re-run produces the same pictures.
// Files that already exist are left alone (the shell script handles --force).

import AppKit
import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let outDir = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".", isDirectory: true)
try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

// MARK: - Small deterministic RNG (xorshift)

struct RNG {
    var state: UInt64
    init(_ seed: UInt64) { state = seed &* 0x9E3779B97F4A7C15 | 1 }
    mutating func next() -> UInt64 {
        state ^= state << 13; state ^= state >> 7; state ^= state << 17
        return state
    }
    mutating func unit() -> CGFloat { CGFloat(next() % 1_000_000) / 1_000_000 }
    mutating func range(_ lo: CGFloat, _ hi: CGFloat) -> CGFloat { lo + (hi - lo) * unit() }
}

func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

func makeContext(_ w: Int, _ h: Int) -> CGContext {
    CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
              space: CGColorSpace(name: CGColorSpace.sRGB)!,
              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
}

func linear(_ ctx: CGContext, _ colors: [UInt32], from: CGPoint, to: CGPoint) {
    let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                       colors: colors.map { color($0) } as CFArray, locations: nil)!
    ctx.drawLinearGradient(g, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}

func radial(_ ctx: CGContext, _ inner: CGColor, _ outer: CGColor, at c: CGPoint, radius: CGFloat) {
    let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: [inner, outer] as CFArray, locations: nil)!
    ctx.drawRadialGradient(g, startCenter: c, startRadius: 0, endCenter: c, endRadius: radius, options: [])
}

/// Film grain: a few levels of per-pixel noise. This is what makes the PNGs big
/// (and what lossy compression removes), like a real photo straight off a camera.
func addGrain(_ ctx: CGContext, amount: Int, seed: UInt64) {
    guard let data = ctx.data else { return }
    let w = ctx.width, h = ctx.height, bpr = ctx.bytesPerRow
    let p = data.bindMemory(to: UInt8.self, capacity: bpr * h)
    var rng = RNG(seed)
    for y in 0..<h {
        let row = p + y * bpr
        for x in 0..<w {
            let r = rng.next()
            let n = Int(r % UInt64(amount * 2 + 1)) - amount
            for c in 0..<3 {
                let i = x * 4 + c
                row[i] = UInt8(clamping: Int(row[i]) + n + Int((r >> (8 * UInt64(c + 1))) & 1))
            }
        }
    }
}

func write(_ image: CGImage, to url: URL, type: UTType, quality: CGFloat? = nil) {
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else { return }
    var props: [CFString: Any] = [:]
    if let quality { props[kCGImageDestinationLossyCompressionQuality] = quality }
    CGImageDestinationAddImage(dest, image, props as CFDictionary)
    CGImageDestinationFinalize(dest)
}

func skip(_ name: String) -> Bool {
    let exists = FileManager.default.fileExists(atPath: outDir.appendingPathComponent(name).path)
    if exists { print("  = \(name) (exists)") }
    return exists
}

// MARK: - Scenes

func beachSunset(_ w: Int, _ h: Int) -> CGContext {
    let ctx = makeContext(w, h)
    let W = CGFloat(w), H = CGFloat(h)
    // Sky (CG origin is bottom-left).
    linear(ctx, [0xFF9A5A, 0xFF6F7D, 0x8A4FB8, 0x2B2D6E], from: CGPoint(x: 0, y: H * 0.42), to: CGPoint(x: 0, y: H))
    radial(ctx, color(0xFFF2B0), color(0xFFB36B, 0), at: CGPoint(x: W * 0.62, y: H * 0.47), radius: H * 0.42)
    ctx.setFillColor(color(0xFFF6D8)); ctx.fillEllipse(in: CGRect(x: W * 0.62 - H * 0.07, y: H * 0.40, width: H * 0.14, height: H * 0.14))
    // Sea.
    ctx.saveGState(); ctx.clip(to: CGRect(x: 0, y: 0, width: W, height: H * 0.42))
    linear(ctx, [0x173464, 0x2E5D96, 0xD9826A], from: CGPoint(x: 0, y: H * 0.12), to: CGPoint(x: 0, y: H * 0.42))
    var rng = RNG(7)
    for _ in 0..<900 {   // sun glitter on the water
        let y = rng.range(H * 0.14, H * 0.41)
        let spread = (H * 0.42 - y) * 0.9 + W * 0.02
        let x = W * 0.62 + rng.range(-spread, spread) * 0.35
        ctx.setFillColor(color(0xFFE2B5, rng.range(0.25, 0.8)))
        ctx.fill(CGRect(x: x, y: y, width: rng.range(W * 0.004, W * 0.02), height: H * 0.0025))
    }
    ctx.restoreGState()
    // Beach.
    let beach = CGMutablePath()
    beach.move(to: CGPoint(x: 0, y: H * 0.16))
    beach.addCurve(to: CGPoint(x: W, y: H * 0.05), control1: CGPoint(x: W * 0.35, y: H * 0.22), control2: CGPoint(x: W * 0.7, y: H * 0.02))
    beach.addLine(to: CGPoint(x: W, y: 0)); beach.addLine(to: .zero); beach.closeSubpath()
    ctx.addPath(beach); ctx.clip()
    linear(ctx, [0x3A2433, 0x8C5A4E, 0xD79C77], from: .zero, to: CGPoint(x: 0, y: H * 0.2))
    ctx.resetClip()
    // Palm silhouette.
    ctx.setStrokeColor(color(0x1B1020)); ctx.setLineWidth(W * 0.012); ctx.setLineCap(.round)
    let trunk = CGMutablePath()
    trunk.move(to: CGPoint(x: W * 0.14, y: H * 0.1))
    trunk.addQuadCurve(to: CGPoint(x: W * 0.2, y: H * 0.72), control: CGPoint(x: W * 0.09, y: H * 0.45))
    ctx.addPath(trunk); ctx.strokePath()
    ctx.setLineWidth(W * 0.006)
    for a in stride(from: -0.9, through: 3.6, by: 0.55) {
        let leaf = CGMutablePath()
        let o = CGPoint(x: W * 0.2, y: H * 0.72)
        leaf.move(to: o)
        let tip = CGPoint(x: o.x + cos(a) * W * 0.13, y: o.y + sin(a) * H * 0.12 - H * 0.06)
        leaf.addQuadCurve(to: tip, control: CGPoint(x: o.x + cos(a) * W * 0.08, y: o.y + sin(a) * H * 0.14 + H * 0.03))
        ctx.addPath(leaf); ctx.strokePath()
    }
    return ctx
}

func mountainLake(_ w: Int, _ h: Int) -> CGContext {
    let ctx = makeContext(w, h)
    let W = CGFloat(w), H = CGFloat(h)
    linear(ctx, [0xB8D8F0, 0x6FA3D8, 0x2C5E9E], from: CGPoint(x: 0, y: H * 0.5), to: CGPoint(x: 0, y: H))
    var rng = RNG(11)
    let layers: [(UInt32, CGFloat, CGFloat)] = [(0x7C8FB0, 0.62, 0.22), (0x51668C, 0.55, 0.18), (0x2F4466, 0.48, 0.14)]
    for (i, layer) in layers.enumerated() {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: H * 0.45))
        var x: CGFloat = 0
        while x <= W {
            path.addLine(to: CGPoint(x: x, y: H * layer.1 + rng.range(-1, 1) * H * layer.2 * (i == 0 ? 1.2 : 0.8)))
            x += W / CGFloat(10 + i * 4)
        }
        path.addLine(to: CGPoint(x: W, y: H * 0.45)); path.closeSubpath()
        ctx.addPath(path); ctx.setFillColor(color(layer.0)); ctx.fillPath()
    }
    // Lake with a soft reflection.
    ctx.saveGState(); ctx.clip(to: CGRect(x: 0, y: 0, width: W, height: H * 0.45))
    linear(ctx, [0x16304F, 0x3E6E9C, 0x9CC2E4], from: .zero, to: CGPoint(x: 0, y: H * 0.45))
    ctx.restoreGState()
    for _ in 0..<1400 {
        ctx.setFillColor(color(0xFFFFFF, rng.range(0.04, 0.16)))
        ctx.fill(CGRect(x: rng.range(0, W), y: rng.range(0, H * 0.44), width: rng.range(W * 0.01, W * 0.06), height: H * 0.002))
    }
    // Pines.
    ctx.setFillColor(color(0x0E2230))
    for i in 0..<26 {
        let x = CGFloat(i) / 25 * W + rng.range(-W * 0.01, W * 0.01)
        let th = rng.range(H * 0.08, H * 0.2)
        let tree = CGMutablePath()
        tree.move(to: CGPoint(x: x - th * 0.18, y: H * 0.44))
        tree.addLine(to: CGPoint(x: x, y: H * 0.44 + th))
        tree.addLine(to: CGPoint(x: x + th * 0.18, y: H * 0.44))
        tree.closeSubpath()
        ctx.addPath(tree); ctx.fillPath()
    }
    return ctx
}

func cityNight(_ w: Int, _ h: Int) -> CGContext {
    let ctx = makeContext(w, h)
    let W = CGFloat(w), H = CGFloat(h)
    linear(ctx, [0x0B0E2A, 0x2A1E5C, 0x7B3F8C, 0xF08A6C], from: CGPoint(x: 0, y: H), to: CGPoint(x: 0, y: H * 0.25))
    var rng = RNG(23)
    var x: CGFloat = 0
    while x < W {
        let bw = rng.range(W * 0.03, W * 0.08)
        let bh = rng.range(H * 0.2, H * 0.68)
        ctx.setFillColor(color(0x10132B)); ctx.fill(CGRect(x: x, y: 0, width: bw, height: bh))
        var wy = H * 0.03
        while wy < bh - H * 0.03 {
            var wx = x + bw * 0.1
            while wx < x + bw * 0.85 {
                if rng.unit() > 0.45 {
                    ctx.setFillColor(color([0xFFD580, 0xFFF1C2, 0x8FD3FF][Int(rng.next() % 3)], rng.range(0.5, 1)))
                    ctx.fill(CGRect(x: wx, y: wy, width: bw * 0.1, height: H * 0.012))
                }
                wx += bw * 0.18
            }
            wy += H * 0.028
        }
        x += bw + rng.range(0, W * 0.01)
    }
    return ctx
}

func productShot(_ w: Int, _ h: Int) -> CGContext {
    let ctx = makeContext(w, h)
    let W = CGFloat(w), H = CGFloat(h)
    linear(ctx, [0xF4EFE8, 0xE3D9CC], from: CGPoint(x: 0, y: H), to: .zero)
    radial(ctx, color(0xFFFFFF, 0.9), color(0xFFFFFF, 0), at: CGPoint(x: W * 0.5, y: H * 0.62), radius: H * 0.6)
    // Shadow.
    ctx.setFillColor(color(0x5A4A3A, 0.25))
    ctx.fillEllipse(in: CGRect(x: W * 0.36, y: H * 0.16, width: W * 0.28, height: H * 0.05))
    // A ceramic mug with a gradient body.
    let body = CGRect(x: W * 0.4, y: H * 0.19, width: W * 0.2, height: H * 0.42)
    ctx.saveGState()
    ctx.addPath(CGPath(roundedRect: body, cornerWidth: W * 0.03, cornerHeight: W * 0.03, transform: nil)); ctx.clip()
    linear(ctx, [0x2F6F6A, 0x58A79C, 0x2A5E5A], from: CGPoint(x: body.minX, y: 0), to: CGPoint(x: body.maxX, y: 0))
    ctx.restoreGState()
    ctx.setStrokeColor(color(0x2F6F6A)); ctx.setLineWidth(W * 0.022)
    ctx.strokeEllipse(in: CGRect(x: body.maxX - W * 0.02, y: H * 0.3, width: W * 0.09, height: H * 0.18))
    ctx.setFillColor(color(0x3B2418)); ctx.fillEllipse(in: CGRect(x: body.minX + W * 0.01, y: body.maxY - H * 0.035, width: body.width - W * 0.02, height: H * 0.05))
    // Steam.
    ctx.setStrokeColor(color(0xFFFFFF, 0.7)); ctx.setLineWidth(W * 0.006); ctx.setLineCap(.round)
    for i in 0..<3 {
        let s = CGMutablePath()
        let x0 = body.midX + CGFloat(i - 1) * W * 0.04
        s.move(to: CGPoint(x: x0, y: body.maxY + H * 0.03))
        s.addCurve(to: CGPoint(x: x0, y: body.maxY + H * 0.2), control1: CGPoint(x: x0 - W * 0.03, y: body.maxY + H * 0.09),
                   control2: CGPoint(x: x0 + W * 0.03, y: body.maxY + H * 0.14))
        ctx.addPath(s); ctx.strokePath()
    }
    return ctx
}

func screenshot(_ w: Int, _ h: Int) -> CGContext {
    let ctx = makeContext(w, h)
    let W = CGFloat(w), H = CGFloat(h)
    linear(ctx, [0x3D4E9E, 0x8A5FBF, 0xE38FB0], from: CGPoint(x: 0, y: 0), to: CGPoint(x: W, y: H))
    ctx.setFillColor(color(0x000000, 0.25)); ctx.fill(CGRect(x: 0, y: H - 48, width: W, height: 48))   // menu bar
    // A window: sidebar + content + some "text" lines and cards.
    let win = CGRect(x: W * 0.12, y: H * 0.1, width: W * 0.76, height: H * 0.78)
    ctx.setShadow(offset: CGSize(width: 0, height: -20), blur: 60, color: color(0x000000, 0.45))
    ctx.addPath(CGPath(roundedRect: win, cornerWidth: 28, cornerHeight: 28, transform: nil))
    ctx.setFillColor(color(0xFBFBFD)); ctx.fillPath()
    ctx.setShadow(offset: .zero, blur: 0)
    ctx.setFillColor(color(0xEEF0F5)); ctx.fill(CGRect(x: win.minX, y: win.minY, width: win.width * 0.22, height: win.height - 60))
    for (i, c) in [0xFF5F57, 0xFEBC2E, 0x28C840].enumerated() {
        ctx.setFillColor(color(UInt32(c))); ctx.fillEllipse(in: CGRect(x: win.minX + 28 + CGFloat(i) * 34, y: win.maxY - 42, width: 22, height: 22))
    }
    var rng = RNG(5)
    for i in 0..<9 {
        ctx.setFillColor(color(0xC9CDD8)); ctx.fill(CGRect(x: win.minX + 36, y: win.maxY - 130 - CGFloat(i) * 70, width: rng.range(140, 260), height: 22))
    }
    let content = win.minX + win.width * 0.26
    ctx.setFillColor(color(0x1D1D1F)); ctx.fill(CGRect(x: content, y: win.maxY - 150, width: 620, height: 44))
    for r in 0..<2 {
        for c in 0..<3 {
            let card = CGRect(x: content + CGFloat(c) * (win.width * 0.23), y: win.maxY - 520 - CGFloat(r) * 400,
                              width: win.width * 0.21, height: 340)
            ctx.addPath(CGPath(roundedRect: card, cornerWidth: 22, cornerHeight: 22, transform: nil)); ctx.saveGState(); ctx.clip()
            linear(ctx, [[0x5B8CFF, 0x06D6A0, 0xFF6B6B, 0xFFD166, 0x8DEDCC, 0xB388FF][r * 3 + c], 0xFFFFFF],
                   from: CGPoint(x: 0, y: card.maxY), to: CGPoint(x: 0, y: card.minY))
            ctx.restoreGState()
        }
    }
    return ctx
}

// MARK: - Photos

func photo(_ name: String, _ w: Int, _ h: Int, grain: Int, seed: UInt64, jpegQuality: CGFloat? = nil,
           _ scene: (Int, Int) -> CGContext) {
    guard !skip(name) else { return }
    let ctx = scene(w, h)
    addGrain(ctx, amount: grain, seed: seed)
    let type: UTType = jpegQuality == nil ? .png : .jpeg
    write(ctx.makeImage()!, to: outDir.appendingPathComponent(name), type: type, quality: jpegQuality)
    print("  + \(name)")
}

photo("Beach-Sunset.png", 3000, 2000, grain: 3, seed: 1, beachSunset)
photo("Mountain-Lake.png", 2800, 1866, grain: 3, seed: 2, mountainLake)
photo("City-Lights.jpg", 4032, 3024, grain: 6, seed: 3, jpegQuality: 0.97, cityNight)
photo("Product-Shot-Final.jpg", 4000, 3000, grain: 6, seed: 4, jpegQuality: 0.98, productShot)
photo("Screenshot 2026-12-09 at 10.24.11.png", 2880, 1800, grain: 1, seed: 5, screenshot)

// Source for the HEIC (sips converts it in the shell script; the temp file is removed there).
if !FileManager.default.fileExists(atPath: outDir.appendingPathComponent("IMG_2048.HEIC").path) {
    let ctx = mountainLake(4032, 3024)
    addGrain(ctx, amount: 4, seed: 6)
    write(ctx.makeImage()!, to: outDir.appendingPathComponent(".heic-source.jpg"), type: .jpeg, quality: 0.95)
}

// MARK: - Video (frames drawn here, encoded with AVAssetWriter)

func renderVideo(_ name: String, seconds: Double, fps: Int32) {
    guard !skip(name) else { return }
    let url = outDir.appendingPathComponent(name)
    let w = 1920, h = 1080
    guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mov) else { return }
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
        AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 24_000_000,
                                          AVVideoMaxKeyFrameIntervalKey: 15],
    ])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
    ])
    writer.add(input)
    writer.startWriting()
    writer.startSession(atSourceTime: .zero)
    let frames = Int(seconds * Double(fps))
    let base = beachSunset(w, h).makeImage()!
    for f in 0..<frames {
        while !input.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.005) }
        var pb: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
        guard let buffer = pb else { continue }
        CVPixelBufferLockBaseAddress(buffer, [])
        let ctx = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: w, height: h, bitsPerComponent: 8,
                            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        // Slow push-in with a little drift, plus moving grain (keeps the bitrate honest).
        let t = CGFloat(f) / CGFloat(frames)
        let scale = 1 + 0.12 * t
        ctx.translateBy(x: CGFloat(w) / 2 - 60 * t, y: CGFloat(h) / 2)
        ctx.scaleBy(x: scale, y: scale)
        ctx.draw(base, in: CGRect(x: -w / 2, y: -h / 2, width: w, height: h))
        ctx.resetClip()
        var rng = RNG(UInt64(100 + f))
        for _ in 0..<3000 {
            ctx.setFillColor(color(0xFFFFFF, rng.range(0.03, 0.12)))
            ctx.fill(CGRect(x: rng.range(-960, 960), y: rng.range(-540, 540), width: 3, height: 3))
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: fps))
    }
    input.markAsFinished()
    let done = DispatchSemaphore(value: 0)
    writer.finishWriting { done.signal() }
    done.wait()
    print("  + \(name)")
}

renderVideo("Sunset-Timelapse.mov", seconds: 5, fps: 30)

// MARK: - Multi-page PDF

func renderPDF(_ name: String) {
    guard !skip(name) else { return }
    let url = outDir.appendingPathComponent(name)
    var box = CGRect(x: 0, y: 0, width: 612, height: 792)
    guard let pdf = CGContext(url as CFURL, mediaBox: &box, [kCGPDFContextTitle: "Q4 Report",
                                                               kCGPDFContextAuthor: "Lumen Studio"] as CFDictionary) else { return }
    let pages: [(String, String)] = [
        ("Q4 Report", "Lumen Studio · Quarterly review · October to December 2026"),
        ("Highlights", "Revenue grew 38% quarter on quarter. Onboarding v2 lifted activation from 41% to 57%. Support tickets per 1,000 users fell by a third after the new help centre went live."),
        ("Product", "We shipped one-tap checkout, offline mode for the mobile app and a redesigned settings area. Crash-free sessions held at 99.8% through the launch week."),
        ("Customers", "New customers in Lisbon, Toronto, Nairobi, Seoul and São Paulo. Net retention reached 118%. The top request for Q1 is shared workspaces."),
        ("Next quarter", "Shared workspaces, a public API and a faster web editor. Hiring two engineers and a designer. Offsite planned for late February."),
    ]
    var rng = RNG(9)
    for (i, page) in pages.enumerated() {
        pdf.beginPDFPage(nil)
        let ns = NSGraphicsContext(cgContext: pdf, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ns
        if i == 0 {
            linear(pdf, [0x2C3E8F, 0x6A4FB8], from: CGPoint(x: 0, y: 792), to: CGPoint(x: 612, y: 0))
            NSAttributedString(string: page.0, attributes: [.font: NSFont.systemFont(ofSize: 54, weight: .bold),
                                                            .foregroundColor: NSColor.white]).draw(at: CGPoint(x: 56, y: 420))
            NSAttributedString(string: page.1, attributes: [.font: NSFont.systemFont(ofSize: 15),
                                                            .foregroundColor: NSColor.white.withAlphaComponent(0.85)]).draw(at: CGPoint(x: 58, y: 390))
        } else {
            NSAttributedString(string: page.0, attributes: [.font: NSFont.systemFont(ofSize: 30, weight: .bold),
                                                            .foregroundColor: NSColor(white: 0.1, alpha: 1)]).draw(at: CGPoint(x: 56, y: 700))
            NSAttributedString(string: page.1, attributes: [.font: NSFont.systemFont(ofSize: 13),
                                                            .foregroundColor: NSColor(white: 0.25, alpha: 1)])
                .draw(in: CGRect(x: 56, y: 560, width: 500, height: 120))
            // A bar chart with a photo-like gradient panel above it (keeps the PDF realistic in size).
            for b in 0..<8 {
                let v = rng.range(0.3, 1)
                pdf.setFillColor(color([0x5B8CFF, 0x06D6A0, 0xFF6B6B, 0xFFD166][b % 4]))
                pdf.fill(CGRect(x: 70 + CGFloat(b) * 60, y: 120, width: 38, height: 300 * v))
            }
            NSAttributedString(string: "Page \(i + 1) of \(pages.count)", attributes: [.font: NSFont.systemFont(ofSize: 10),
                                                                                         .foregroundColor: NSColor.gray]).draw(at: CGPoint(x: 520, y: 40))
            let photo = [beachSunset, mountainLake, cityNight, productShot][i - 1](1800, 600)
            addGrain(photo, amount: 3, seed: UInt64(40 + i))
            pdf.draw(photo.makeImage()!, in: CGRect(x: 56, y: 440, width: 500, height: 110))
        }
        NSGraphicsContext.restoreGraphicsState()
        pdf.endPDFPage()
    }
    pdf.closePDF()
    print("  + \(name)")
}

renderPDF("Q4 Report.pdf")

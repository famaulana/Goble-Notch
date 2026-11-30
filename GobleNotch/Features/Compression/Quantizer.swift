import Compression
import Foundation

/// 256-colour palette builder (median cut in RGBA) + Floyd–Steinberg mapping.
/// Pure Swift, deterministic, runs off the main thread.
enum Quantizer {
    struct Color: Hashable { var r, g, b, a: UInt8 }

    /// Builds up to `colors` palette entries from (a sample of) the pixels.
    static func palette(from img: RGBA, colors: Int) -> [Color] {
        // Sample at most ~250k pixels; fully transparent pixels collapse to one entry.
        let total = img.width * img.height
        let step = max(1, total / 250_000)
        var samples: [Color] = []
        samples.reserveCapacity(total / step + 1)
        var hasTransparent = false
        var i = 0
        while i < total {
            let o = i * 4
            let a = img.data[o + 3]
            if a < 8 { hasTransparent = true }
            else { samples.append(Color(r: img.data[o], g: img.data[o + 1], b: img.data[o + 2], a: a)) }
            i += step
        }
        // Few distinct colours already? Use them exactly (lossless palette).
        let distinct = Set(samples)
        let budget = colors - (hasTransparent ? 1 : 0)
        var result: [Color]
        if distinct.count <= budget {
            result = Array(distinct)
        } else {
            var boxes: [ArraySlice<Color>] = [samples[...]]
            while boxes.count < budget {
                // Split the box with the widest channel range × population.
                guard let (idx, channel) = widestBox(boxes) else { break }
                var box = Array(boxes[idx])
                box.sort { value($0, channel) < value($1, channel) }
                let mid = box.count / 2
                boxes[idx] = box[..<mid]
                boxes.append(box[mid...])
            }
            result = boxes.map(average)
        }
        if hasTransparent { result.insert(Color(r: 0, g: 0, b: 0, a: 0), at: 0) }
        // PNG tRNS works best with transparent entries first.
        return result.sorted { $0.a < $1.a }
    }

    private static func value(_ c: Color, _ ch: Int) -> UInt8 {
        switch ch { case 0: c.r; case 1: c.g; case 2: c.b; default: c.a }
    }

    private static func widestBox(_ boxes: [ArraySlice<Color>]) -> (Int, Int)? {
        var best: (Int, Int)?
        var bestScore = 0.0
        for (i, box) in boxes.enumerated() where box.count > 1 {
            var lo = [UInt8](repeating: 255, count: 4), hi = [UInt8](repeating: 0, count: 4)
            for c in box {
                for ch in 0..<4 { let v = value(c, ch); lo[ch] = min(lo[ch], v); hi[ch] = max(hi[ch], v) }
            }
            // Perceptual weights: green matters most, alpha a lot.
            let weights = [0.30, 0.59, 0.11, 0.6]
            for ch in 0..<4 {
                let score = Double(hi[ch] - lo[ch]) * weights[ch] * Double(box.count).squareRoot()
                if score > bestScore { bestScore = score; best = (i, ch) }
            }
        }
        return best
    }

    private static func average(_ box: ArraySlice<Color>) -> Color {
        var r = 0, g = 0, b = 0, a = 0
        for c in box { r += Int(c.r); g += Int(c.g); b += Int(c.b); a += Int(c.a) }
        let n = max(1, box.count)
        return Color(r: UInt8(r / n), g: UInt8(g / n), b: UInt8(b / n), a: UInt8(a / n))
    }

    /// Maps every pixel to a palette index, with Floyd–Steinberg error diffusion (RGB) and a
    /// 15-bit colour cache so the nearest-colour search runs once per colour bucket.
    static func map(_ img: RGBA, palette: [Color], dither: Bool) -> [UInt8] {
        let w = img.width, h = img.height
        var out = [UInt8](repeating: 0, count: w * h)
        var cache = [Int16](repeating: -1, count: 1 << 18)         // 5 bits RGB + 3 bits alpha
        var errCur = [Float](repeating: 0, count: (w + 2) * 3)
        var errNext = [Float](repeating: 0, count: (w + 2) * 3)
        let pr = palette.map { Float($0.r) }, pg = palette.map { Float($0.g) }
        let pb = palette.map { Float($0.b) }, pa = palette.map { Float($0.a) }

        func nearest(_ r: Float, _ g: Float, _ b: Float, _ a: Float) -> Int {
            let key = (Int(r) >> 3) << 13 | (Int(g) >> 3) << 8 | (Int(b) >> 3) << 3 | (Int(a) >> 5)
            if cache[key] >= 0 { return Int(cache[key]) }
            var best = 0
            var bestD = Float.greatestFiniteMagnitude
            for i in 0..<palette.count {
                let dr = (r - pr[i]) * 0.30, dg = (g - pg[i]) * 0.59, db = (b - pb[i]) * 0.11, da = (a - pa[i]) * 0.6
                let d = dr * dr + dg * dg + db * db + da * da
                if d < bestD { bestD = d; best = i }
            }
            cache[key] = Int16(best)
            return best
        }

        for y in 0..<h {
            for i in errNext.indices { errNext[i] = 0 }
            for x in 0..<w {
                let o = (y * w + x) * 4
                let a = Float(img.data[o + 3])
                let e = (x + 1) * 3
                var r = Float(img.data[o]), g = Float(img.data[o + 1]), b = Float(img.data[o + 2])
                if dither && a > 16 {
                    r = min(255, max(0, r + errCur[e])); g = min(255, max(0, g + errCur[e + 1])); b = min(255, max(0, b + errCur[e + 2]))
                }
                let idx = nearest(r, g, b, a)
                out[y * w + x] = UInt8(idx)
                guard dither && a > 16 else { continue }
                // Slightly damped (×0.85) diffusion avoids noisy speckles in flat areas.
                let er = (r - pr[idx]) * 0.85, eg = (g - pg[idx]) * 0.85, eb = (b - pb[idx]) * 0.85
                errCur[e + 3] += er * 7 / 16; errCur[e + 4] += eg * 7 / 16; errCur[e + 5] += eb * 7 / 16
                errNext[e - 3] += er * 3 / 16; errNext[e - 2] += eg * 3 / 16; errNext[e - 1] += eb * 3 / 16
                errNext[e] += er * 5 / 16; errNext[e + 1] += eg * 5 / 16; errNext[e + 2] += eb * 5 / 16
                errNext[e + 3] += er / 16; errNext[e + 4] += eg / 16; errNext[e + 5] += eb / 16
            }
            swap(&errCur, &errNext)
        }
        return out
    }

    /// Back to RGBA, to measure SSIM against the original.
    static func render(_ indices: [UInt8], palette: [Color], width: Int, height: Int) -> RGBA {
        var data = [UInt8](repeating: 0, count: width * height * 4)
        for (i, idx) in indices.enumerated() {
            let c = palette[Int(idx)]
            data[i * 4] = c.r; data[i * 4 + 1] = c.g; data[i * 4 + 2] = c.b; data[i * 4 + 3] = c.a
        }
        return RGBA(width: width, height: height, data: data)
    }
}

/// Minimal indexed-colour PNG encoder (IHDR, PLTE, tRNS, IDAT, IEND).
/// ImageIO can't write palette PNGs with per-entry alpha; this can.
enum PNGWriter {
    static func writeIndexed(width: Int, height: Int, palette: [Quantizer.Color], indices: [UInt8], to url: URL) throws {
        var png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])

        var ihdr = Data()
        ihdr.append(be32(UInt32(width))); ihdr.append(be32(UInt32(height)))
        ihdr.append(contentsOf: [8, 3, 0, 0, 0])                 // 8-bit, palette, deflate, filter 0, no interlace
        png.append(chunk("IHDR", ihdr))

        png.append(chunk("PLTE", Data(palette.flatMap { [$0.r, $0.g, $0.b] })))
        if let lastAlpha = palette.lastIndex(where: { $0.a < 255 }) {
            png.append(chunk("tRNS", Data(palette[...lastAlpha].map(\.a))))
        }

        // Scanlines with filter byte 0 (None: best for palette images).
        var raw = Data(capacity: (width + 1) * height)
        for y in 0..<height {
            raw.append(0)
            raw.append(contentsOf: indices[(y * width)..<((y + 1) * width)])
        }
        png.append(chunk("IDAT", try zlib(raw)))
        png.append(chunk("IEND", Data()))
        try png.write(to: url)
    }

    /// zlib stream = 2-byte header + raw DEFLATE (Compression framework) + Adler-32.
    private static func zlib(_ input: Data) throws -> Data {
        let capacity = input.count + input.count / 10 + 1024
        var deflated = Data(count: capacity)
        let size = deflated.withUnsafeMutableBytes { dst in
            input.withUnsafeBytes { src in
                compression_encode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, capacity,
                                          src.bindMemory(to: UInt8.self).baseAddress!, input.count,
                                          nil, COMPRESSION_ZLIB)
            }
        }
        guard size > 0 else { throw CocoaError(.fileWriteUnknown) }
        var out = Data([0x78, 0xDA])                               // max-compression header
        out.append(deflated.prefix(size))
        var a: UInt32 = 1, b: UInt32 = 0
        for byte in input { a = (a + UInt32(byte)) % 65521; b = (b + a) % 65521 }
        out.append(be32((b << 16) | a))
        return out
    }

    private static func chunk(_ type: String, _ data: Data) -> Data {
        var c = Data()
        c.append(be32(UInt32(data.count)))
        let typeAndData = Data(type.utf8) + data
        c.append(typeAndData)
        c.append(be32(crc32(typeAndData)))
        return c
    }

    private static func be32(_ v: UInt32) -> Data { Data([UInt8(v >> 24), UInt8((v >> 16) & 0xFF), UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)]) }

    private static let crcTable: [UInt32] = (0..<256).map { n -> UInt32 in
        var c = UInt32(n)
        for _ in 0..<8 { c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }
        return c
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var c: UInt32 = 0xFFFFFFFF
        for byte in data { c = crcTable[Int((c ^ UInt32(byte)) & 0xFF)] ^ (c >> 8) }
        return c ^ 0xFFFFFFFF
    }
}

/// Optional Homebrew encoders (the "brew plugin" idea): used automatically when installed.
///   pngquant (GPL, run as a separate program) · oxipng (MIT) · mozjpeg's cjpeg (BSD-style)
enum ExternalTools {
    private static let roots: [String] = {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ["/opt/homebrew", "/usr/local", "\(home)/.homebrew", "\(home)/homebrew"]
    }()

    private static func find(_ relative: [String]) -> URL? {
        for root in roots {
            for rel in relative where FileManager.default.isExecutableFile(atPath: "\(root)/\(rel)") {
                return URL(fileURLWithPath: "\(root)/\(rel)")
            }
        }
        return nil
    }

    static var pngquant: URL? { find(["bin/pngquant"]) }
    static var oxipng: URL? { find(["bin/oxipng"]) }
    /// mozjpeg is keg-only: its cjpeg lives under opt/mozjpeg.
    static var mozjpeg: URL? { find(["opt/mozjpeg/bin/cjpeg"]) }
    /// Only needed for WebP output on macOS versions whose ImageIO can't encode WebP.
    static var cwebp: URL? { find(["bin/cwebp"]) }

    static var installCommand: String { "brew install pngquant oxipng mozjpeg" }

    /// Runs a tool synchronously (call off the main thread). Returns the exit status.
    @discardableResult
    static func run(_ tool: URL, _ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = tool
        p.arguments = args
        p.standardOutput = Pipe()
        p.standardError = Pipe()
        guard (try? p.run()) != nil else { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }
}

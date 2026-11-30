import AppKit
import SwiftUI

/// Original pixel-art pets (16 × 14 px), in the chunky "desk pet" style.
/// Each sprite is text: one character per pixel, facing RIGHT (mirrored for left).
///   .  transparent   K  outline / pupils   B  body (user colour)   D  darker body
///   L  lighter belly W  white              P  pink                 O  orange (beak/feet)
///   E  eye (K when open, D when closed)
enum PixelPet {
    static let width = 16
    static let height = 14          // 12 body rows + 2 leg rows

    enum Frame: Hashable { case walkA, walkB, sit }

    // MARK: Bodies (12 rows)

    static func body(_ s: PetSpecies) -> [String] {
        switch s {
        case .cat: [
            "................",
            ".........K...K..",
            "........KBK.KBK.",
            "........KBBKBBK.",
            "........KBBBBBK.",
            ".K......KBEBEBK.",
            "KBK.....KBBPBBK.",
            "KBK....KKBBBBK..",
            ".KBKKKKBBBBBBK..",
            "..KBBBBBBBBBBK..",
            "..KBBBLLLLBBBK..",
            "..KKKKKKKKKKKK..",
        ]
        case .dog: [
            "................",
            "................",
            "........KKKKK...",
            ".......KBBBBBK..",
            "......KDBBBEBKK.",
            ".KK...KDBBBBBBBK",
            "KBBK..KDBBBBBKKK",
            ".KBK..KKBBBBBK..",
            "..KBKKKBBBBBBK..",
            "..KBBBBBBBBBBK..",
            "..KBBBLLLLBBBK..",
            "..KKKKKKKKKKKK..",
        ]
        case .fox: [
            "................",
            ".........K...K..",
            "........KBK.KBK.",
            "........KBBKBBK.",
            "........KBBBBBK.",
            "KK......KBEBEBKK",
            "KWK.....KBBBBBWK",
            "KWBK...KKBBBBK..",
            ".KBBKKKBBBBBBK..",
            "..KBBBBBBBBBBK..",
            "..KBBBLLLLBBBK..",
            "..KKKKKKKKKKKK..",
        ]
        case .bunny: [
            "..........K..K..",
            ".........KBKKBK.",
            ".........KPKKPK.",
            ".........KBKKBK.",
            "........KBBBBBBK",
            "........KBEBBEBK",
            "........KBBPBBBK",
            ".KK.....KBBBBBK.",
            "KWWKKKKKBBBBBBK.",
            ".KKBBBBBBBBBBK..",
            "..KBBBLLLLBBBK..",
            "..KKKKKKKKKKKK..",
        ]
        case .chick: [
            "................",
            "........K.......",
            ".......KBK......",
            "......KKBBKK....",
            ".....KBBBBBBK...",
            "....KBBBBBEBBK..",
            "....KBBBBBBBBOO.",
            "...KBDDDBBBBBK..",
            "...KBBDDBBBBBK..",
            "...KBBBBLLLBBK..",
            "....KBBBBBBBK...",
            ".....KKKKKKK....",
        ]
        case .frog: [
            "................",
            "................",
            "................",
            ".....KKK..KKK...",
            "....KBEBKKBEBK..",
            "....KBBBBBBBBK..",
            "...KBBBBBBBBBBK.",
            "...KBBKKKKKBBBK.",
            "..KBBBBBBBBBBBBK",
            "..KBBLLLLLLLLBBK",
            "..KDBBBBBBBBBBDK",
            "...KKKKKKKKKKKK.",
        ]
        case .blob: [
            "................",
            "................",
            "................",
            "................",
            ".....KKKKKK.....",
            "....KBBBBBBK....",
            "...KBBBBBBBBK...",
            "..KBBBEBBBEBBK..",
            "..KBBPBBBBBPBK..",
            "..KBBBBBBBBBBK..",
            "..KBBBLLLLBBBK..",
            "...KKKKKKKKKK...",
        ]
        }
    }

    // MARK: Legs (2 rows)

    static func legs(_ s: PetSpecies, _ f: Frame) -> [String] {
        switch s {
        case .cat, .dog, .fox, .bunny:
            switch f {
            case .walkA: ["...KBK....KBK...", "...KK.....KK...."]
            case .walkB: ["....KBK..KBK....", "....KK...KK....."]
            case .sit:   ["..KBBK....KBBK..", "..KKKK....KKKK.."]
            }
        case .chick:
            switch f {
            case .walkA: [".....O...O......", "....OO..OO......"]
            case .walkB: ["......O.O.......", ".....OO.OO......"]
            case .sit:   ["......O..O......", ".....OO.OO......"]
            }
        case .frog:
            ["...KBK.....KBK..", "..KKK.....KKK..."]
        case .blob:
            ["................", "................"]
        }
    }

    // MARK: Rendering (paths cached per species/frame/eyes)

    private struct Key: Hashable { let species: PetSpecies; let frame: Frame; let eyesClosed: Bool }
    @MainActor private static var cache: [Key: [Character: Path]] = [:]

    @MainActor
    private static func paths(_ key: Key) -> [Character: Path] {
        if let hit = cache[key] { return hit }
        var out: [Character: Path] = [:]
        let rows = body(key.species) + legs(key.species, key.frame)
        for (y, row) in rows.enumerated() {
            for (x, ch) in row.enumerated() where ch != "." {
                var c = ch
                if c == "E" { c = key.eyesClosed ? "D" : "K" }
                out[c, default: Path()].addRect(CGRect(x: x, y: y, width: 1, height: 1))
            }
        }
        // Closed eyes: a 1-px dark lid line under each eye position.
        if key.eyesClosed {
            for (y, row) in rows.enumerated() {
                for (x, ch) in row.enumerated() where ch == "E" {
                    out["K", default: Path()].addRect(CGRect(x: CGFloat(x) - 0.5, y: CGFloat(y) + 0.6, width: 2, height: 0.4))
                }
            }
        }
        cache[key] = out
        return out
    }

    /// Draws the sprite with its top-left at `origin`, one sprite pixel = `pixel` points.
    @MainActor
    static func draw(_ gc: inout GraphicsContext, species: PetSpecies, color: Color, frame: Frame,
                     eyesClosed: Bool, origin: CGPoint, pixel: CGFloat, facingLeft: Bool) {
        let colors = palette(color)
        var t = CGAffineTransform(translationX: origin.x, y: origin.y).scaledBy(x: pixel, y: pixel)
        if facingLeft { t = t.translatedBy(x: CGFloat(width), y: 0).scaledBy(x: -1, y: 1) }
        for (ch, path) in paths(Key(species: species, frame: frame, eyesClosed: eyesClosed)) {
            gc.fill(path.applying(t), with: .color(colors[ch] ?? .clear))
        }
    }

    private static func palette(_ body: Color) -> [Character: Color] {
        let ns = NSColor(body).usingColorSpace(.sRGB) ?? .systemTeal
        let dark = Color(nsColor: ns.blended(withFraction: 0.3, of: .black) ?? ns)
        let light = Color(nsColor: ns.blended(withFraction: 0.5, of: .white) ?? ns)
        return ["K": Color(red: 0.1, green: 0.1, blue: 0.14), "B": body, "D": dark, "L": light,
                "W": .white, "P": Color(hex: "FF8CA6"), "O": Color(hex: "FF9F3A")]
    }
}

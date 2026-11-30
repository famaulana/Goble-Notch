import AppKit
import SwiftUI

// MARK: - Look (species + colour), picked by the user

enum PetSpecies: String, CaseIterable, Codable, Identifiable {
    case blob, cat, dog, fox, bunny, chick, frog
    var id: Self { self }
    var title: String {
        switch self {
        case .blob: "Pip"
        case .cat: "Cat"
        case .dog: "Dog"
        case .fox: "Fox"
        case .bunny: "Bunny"
        case .chick: "Chick"
        case .frog: "Frog"
        }
    }
}

struct PetLook: Equatable {
    var species: PetSpecies
    var color: Color
    /// Pip Wardrobe (Pro). AppSettings.petLook only fills these in while Pro is on.
    var hat: PetHat = .noHat
    var skin: PetSkin = .plain

    /// Curated palette; the colour well allows any colour on top of these.
    static let palette: [(name: String, hex: String)] = [
        ("Mint", "8DEDCC"), ("Peach", "FFB38A"), ("Fox", "F28A3C"), ("Lavender", "C3B1FF"),
        ("Sky", "8FD3FF"), ("Lemon", "FFE27A"), ("Rose", "FF9DB5"), ("Snow", "F2F2F7"),
        ("Cocoa", "9C6B4E"), ("Charcoal", "6B6B78"),
    ]
    static let `default` = PetLook(species: .blob, color: Color(hex: "8DEDCC"))
}

// MARK: - Sprite view

/// A pixel pet in a strip. `size` = sprite height in points (16 × 14 px sprite).
/// Canvas + TimelineView ≤ 30 fps, paused when not animated (still frame → 0 % CPU).
/// The view is `height(for:)` tall: sprite + headroom for hops and the "z".
struct PetSpriteView: View {
    var state: PetState
    var size: CGFloat
    var look: PetLook = .default
    /// Walk left ↔ right across the available width, facing the walking direction.
    var wander: Bool = false
    /// Where a non-wandering pet stands, 0 = left … 1 = right.
    var restPosition: CGFloat = 0.5
    var walkSpeed: Double = 0.35
    var animated: Bool = true
    var fps: Double = Motion.spriteFPS
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func height(for size: CGFloat) -> CGFloat { size * 1.35 }
    var pixel: CGFloat { size / CGFloat(PixelPet.height) }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / fps, paused: reduceMotion || !animated)) { ctx in
            Canvas { gc, sz in draw(&gc, sz, ctx.date.timeIntervalSinceReferenceDate) }
        }
        .frame(width: wander ? nil : pixel * CGFloat(PixelPet.width) + 2, height: Self.height(for: size))
        .accessibilityLabel("\(look.species.title) is \(String(describing: state))")
    }

    private func draw(_ gc: inout GraphicsContext, _ sz: CGSize, _ t: Double) {
        let spriteW = pixel * CGFloat(PixelPet.width)
        let walking = wander && animated && state != .napping
        let travel = max(0, sz.width - spriteW)
        let phase = walking ? 0.5 - 0.5 * cos(t * walkSpeed) : Double(restPosition)
        let facingLeft = walking ? sin(t * walkSpeed) < 0 : false

        let frame: PixelPet.Frame
        if walking { frame = Int(t * 6) % 2 == 0 ? .walkA : .walkB }
        else { frame = .sit }

        let hop: CGFloat = state == .happy ? CGFloat(abs(sin(t * 9))) * size * 0.25 : 0
        let x = (travel * CGFloat(phase)).rounded()
        let y = sz.height - size - hop
        let blink = animated && state != .napping && fmod(t, 4.2) < 0.15
        PixelPet.draw(&gc, look: look, frame: frame,
                      eyesClosed: state == .napping || state == .happy || blink,
                      origin: CGPoint(x: x, y: y), pixel: pixel, facingLeft: facingLeft)

        if state == .napping {
            let p: CGFloat = animated ? CGFloat(fmod(t * 0.5, 1)) : 0.35
            let z = Text("z").font(.system(size: max(7, size * 0.38), weight: .heavy, design: .monospaced))
                .foregroundColor(.white.opacity(Double(0.8 * (1 - p))))
            gc.draw(z, at: CGPoint(x: min(x + spriteW, sz.width - 4), y: y + size * 0.15 - p * size * 0.3))
        }
    }
}

extension Color {
    init(hex: String) {
        var v: UInt64 = 0
        Scanner(string: hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))).scanHexInt64(&v)
        self.init(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }

    var hexString: String {
        let c = NSColor(self).usingColorSpace(.sRGB) ?? .white
        return String(format: "%02X%02X%02X", Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255))
    }
}

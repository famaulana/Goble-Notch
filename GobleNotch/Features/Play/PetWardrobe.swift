import SwiftUI

/// Pip Wardrobe (Goble Pro): hats and skins drawn in the same pixel style as the pets.
/// Hats are text sprites, one character per pixel, placed on top of the pet's head.
///   R red  Y gold  W white  P pink  B blue  G green  K outline  N navy  O orange
enum PetHat: String, CaseIterable, Codable, Identifiable {
    case noHat, party, crown, beanie, peci, merahPutih, santa, grad, bow, flower

    var id: Self { self }

    var title: String {
        switch self {
        case .noHat: "No hat"
        case .party: "Party hat"
        case .crown: "Crown"
        case .beanie: "Beanie"
        case .peci: "Peci"
        case .merahPutih: "Merah Putih"
        case .santa: "Santa hat"
        case .grad: "Grad cap"
        case .bow: "Bow"
        case .flower: "Flower"
        }
    }

    /// Fits under a picker tile.
    var shortTitle: String {
        switch self {
        case .noHat: "None"
        case .party: "Party"
        case .santa: "Santa"
        case .grad: "Grad"
        default: title
        }
    }

    /// Seasonal label shown in the picker (all hats stay available all year).
    var season: String? {
        switch self {
        case .peci: "Ramadan & Lebaran"
        case .merahPutih: "17 Agustus"
        case .santa: "December"
        case .grad: "Graduation"
        default: nil
        }
    }

    var pixels: [String] {
        switch self {
        case .noHat: []
        case .party: ["...W...", "...P...", "..PYP..", ".PRPYP.", "PYPRPYP"]
        case .crown: ["Y.Y.Y.Y", "YYYYYYY", "YRYBYRY"]
        case .beanie: ["...W...", "..RRR..", ".RRRRR.", "WWWWWWW"]
        case .peci: [".NNNNN.", "NNNNNNN", "NNNNNNN"]
        case .merahPutih: ["RRRRRRR", "WWWWWWW"]
        case .santa: ["....RRW", "...RRR.", "..RRRR.", "WWWWWWW"]
        case .grad: ["KKKKKKK", ".KKKKKY", "..KKK.Y"]
        case .bow: ["PP.PP", "PPPPP", "PP.PP"]
        case .flower: [".P.", "PYP", ".P."]
        }
    }
}

enum PetSkin: String, CaseIterable, Codable, Identifiable {
    case plain, gold, ghost, midnight

    var id: Self { self }

    var title: String {
        switch self {
        case .plain: "Your colour"
        case .gold: ProStore.everythingFree ? "Golden" : "Golden (Supporter)"
        case .ghost: "Ghost"
        case .midnight: "Starry"
        }
    }

    var shortTitle: String {
        switch self {
        case .plain: "Classic"
        case .gold: "Golden"
        case .ghost: "Ghost"
        case .midnight: "Starry"
        }
    }

    /// Body colour override (nil = the user's colour).
    var color: Color? {
        switch self {
        case .plain, .ghost: nil
        case .gold: Color(hex: "F5B92E")
        case .midnight: Color(hex: "2E3A8C")
        }
    }

    var opacity: Double { self == .ghost ? 0.55 : 1 }

    /// Sparkle colour drawn on two body pixels.
    var sparkle: Color? {
        switch self {
        case .gold: .white
        case .midnight: Color(hex: "FFE27A")
        default: nil
        }
    }
}

extension PixelPet {
    private static let hatColors: [Character: Color] = [
        "R": Color(hex: "FF453A"), "Y": Color(hex: "FFD60A"), "W": .white, "P": Color(hex: "FF8CA6"),
        "B": Color(hex: "0A84FF"), "G": Color(hex: "30D158"), "K": Color(red: 0.1, green: 0.1, blue: 0.14),
        "N": Color(hex: "2B2B3A"), "O": Color(hex: "FF9F3A"),
    ]

    /// Top row and centre column of a species' head, in sprite pixels.
    @MainActor private static var headCache: [PetSpecies: (top: Int, center: CGFloat)] = [:]

    @MainActor
    static func head(_ s: PetSpecies) -> (top: Int, center: CGFloat) {
        if let hit = headCache[s] { return hit }
        let rows = body(s)
        var result: (top: Int, center: CGFloat) = (0, CGFloat(width) / 2)
        for (y, row) in rows.enumerated() {
            let xs = row.enumerated().filter { $0.element != "." }.map(\.offset)
            if let lo = xs.min(), let hi = xs.max() {
                result = (y, CGFloat(lo + hi + 1) / 2)
                break
            }
        }
        headCache[s] = result
        return result
    }

    /// Draws a pet with its look: colour, skin and hat. Use this everywhere a pet is drawn.
    @MainActor
    static func draw(_ gc: inout GraphicsContext, look: PetLook, frame: Frame, eyesClosed: Bool,
                     origin: CGPoint, pixel: CGFloat, facingLeft: Bool) {
        var layer = gc
        layer.opacity = look.skin.opacity
        draw(&layer, species: look.species, color: look.skin.color ?? look.color, frame: frame,
             eyesClosed: eyesClosed, origin: origin, pixel: pixel, facingLeft: facingLeft)

        var t = CGAffineTransform(translationX: origin.x, y: origin.y).scaledBy(x: pixel, y: pixel)
        if facingLeft { t = t.translatedBy(x: CGFloat(width), y: 0).scaledBy(x: -1, y: 1) }

        if let sparkle = look.skin.sparkle {
            let rows = body(look.species)
            var path = Path()
            var placed = 0
            for (y, row) in rows.enumerated().reversed() where placed < 2 && y % 3 == 1 {
                if let x = Array(row).lastIndex(of: "B") {
                    path.addRect(CGRect(x: x - 1, y: y, width: 1, height: 1))
                    placed += 1
                }
            }
            gc.fill(path.applying(t), with: .color(sparkle))
        }

        let hat = look.hat.pixels
        guard !hat.isEmpty else { return }
        let anchor = Self.head(look.species)
        let w = CGFloat(hat.map(\.count).max() ?? 0)
        let x0 = (anchor.center - w / 2).rounded()
        let y0 = CGFloat(anchor.top - hat.count + 1)
        var paths: [Character: Path] = [:]
        for (y, row) in hat.enumerated() {
            for (x, ch) in row.enumerated() where ch != "." {
                paths[ch, default: Path()].addRect(CGRect(x: x0 + CGFloat(x), y: y0 + CGFloat(y), width: 1, height: 1))
            }
        }
        for (ch, path) in paths {
            gc.fill(path.applying(t), with: .color(hatColors[ch] ?? .white))
        }
    }
}

import SwiftUI

/// Play page "Pet" mode, desk-pet style: the pet wanders around, and you can throw a ball.
/// Click to toss it, or drag and release to throw with that speed. The pet runs after it,
/// picks it up and brings it back. Runs at ≤ 30 fps only while the Play page is visible.
struct PetPlayground: View {
    let engine: PlayEngine
    let look: PetLook
    private var world: FetchWorld { engine.world }

    var body: some View {
        GeometryReader { geo in
            TimelineView(.animation(minimumInterval: 1 / Motion.spriteFPS)) { ctx in
                Canvas { gc, size in
                    world.step(to: ctx.date, size: size)
                    world.draw(&gc, size: size, look: look)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onEnded { v in
                    let moved = hypot(v.translation.width, v.translation.height) > 8
                    if !moved && world.hitsPet(v.location) { engine.pet(); return }
                    let vel = moved
                        ? CGVector(dx: (v.predictedEndLocation.x - v.location.x) * 3,
                                   dy: (v.predictedEndLocation.y - v.location.y) * 3)
                        : CGVector(dx: CGFloat.random(in: -220...220), dy: -CGFloat.random(in: 260...380))
                    world.throwBall(from: v.location, velocity: vel)
                })
            .onChange(of: world.fetches) { _, _ in engine.played() }
            .onChange(of: world.lastPatted) { _, _ in engine.played() }
            .overlay(alignment: .topLeading) {
                HStack(spacing: Tokens.Spacing.s) {
                    Button { world.throwBall(from: CGPoint(x: geo.size.width - 24, y: 12),
                                             velocity: CGVector(dx: -CGFloat.random(in: 180...320), dy: -120)) } label: {
                        Label("Throw ball", systemImage: "tennisball.fill").font(Tokens.Typography.caption)
                    }
                    .buttonStyle(.plain).foregroundStyle(Tokens.Color.text)
                    if world.fetches > 0 {
                        Text("Fetched \(world.fetches)×").font(Tokens.Typography.caption)
                            .foregroundStyle(Tokens.Color.textSecondary)
                    }
                }
            }
        }
        .accessibilityLabel("\(look.species.title) playground. Click to throw a ball.")
    }
}

@Observable
@MainActor
final class FetchWorld {
    private(set) var fetches = 0

    /// Bumps when the pet is clicked directly (counts as petting).
    private(set) var lastPatted = Date.distantPast

    enum Mode { case wander, chase, carry, celebrate, goEat, eating, petted }

    struct Particle { var p: CGPoint; var v: CGVector; var life: Double; let heart: Bool }
    @ObservationIgnored private var particles: [Particle] = []
    @ObservationIgnored private var food: CGPoint?
    @ObservationIgnored private var foodV: CGFloat = 0
    @ObservationIgnored private var bites = 0
    @ObservationIgnored private var modeUntil = Date.distantPast
    @ObservationIgnored private var nextBite = Date.distantPast
    @ObservationIgnored private var mode: Mode = .wander
    @ObservationIgnored private var petX: CGFloat = -1
    @ObservationIgnored private var targetX: CGFloat = 0
    @ObservationIgnored private var nextDecision = Date.distantPast
    @ObservationIgnored private var facingLeft = false
    @ObservationIgnored private var moving = false
    @ObservationIgnored private var hop: CGFloat = 0
    @ObservationIgnored private var celebrateUntil = Date.distantPast

    @ObservationIgnored private var ball: CGPoint?
    @ObservationIgnored private var ballV = CGVector.zero
    @ObservationIgnored private var throwX: CGFloat = 0
    @ObservationIgnored private var last: Date?
    @ObservationIgnored private var size = CGSize(width: 400, height: 120)

    static let ballR: CGFloat = 7
    static let pixel: CGFloat = 4
    var petW: CGFloat { Self.pixel * CGFloat(PixelPet.width) }
    var petH: CGFloat { Self.pixel * CGFloat(PixelPet.height) }
    var ground: CGFloat { size.height - 2 }

    /// 🥕: a carrot drops in front of the pet; it walks over and eats it in 3 bites.
    func feed() {
        let ahead: CGFloat = facingLeft ? -70 : 70
        var x = petX + ahead
        if x < 20 || x > size.width - 20 { x = petX - ahead }
        food = CGPoint(x: max(12, min(size.width - 12, x)), y: 4)
        foodV = 0
        bites = 3
        mode = .goEat
    }

    /// ✋: a hand pets it; eyes close, it wiggles, hearts float up.
    func pat() {
        mode = .petted
        modeUntil = Date.now.addingTimeInterval(1.6)
        lastPatted = .now
        for i in 0..<4 { spawnHeart(delay: Double(i) * 0.25) }
    }

    /// Clicking the pet itself = petting.
    func hitsPet(_ p: CGPoint) -> Bool {
        abs(p.x - petX) < petW / 2 && p.y > ground - petH
    }

    private func spawnHeart(delay: Double = 0) {
        particles.append(Particle(p: CGPoint(x: petX + CGFloat.random(in: -14...14), y: ground - petH - 4),
                                  v: CGVector(dx: CGFloat.random(in: -12...12), dy: -38), life: 1.3 + delay, heart: true))
    }

    private func spawnCrumbs(at p: CGPoint) {
        for _ in 0..<5 {
            particles.append(Particle(p: p, v: CGVector(dx: CGFloat.random(in: -60...60), dy: -CGFloat.random(in: 60...140)),
                                      life: 0.6, heart: false))
        }
    }

    func throwBall(from p: CGPoint, velocity: CGVector) {
        ball = CGPoint(x: p.x, y: min(p.y, ground - Self.ballR))
        ballV = CGVector(dx: max(-900, min(900, velocity.dx)), dy: max(-900, min(600, velocity.dy)))
        throwX = petX
        mode = .chase
    }

    func step(to date: Date, size: CGSize) {
        self.size = size
        if petX < 0 { petX = size.width / 2; targetX = petX }
        let dt = CGFloat(min(date.timeIntervalSince(last ?? date), 1 / 15))
        last = date

        // Ball physics
        if var b = ball, mode != .carry {
            ballV.dy += 1100 * dt
            b.x += ballV.dx * dt
            b.y += ballV.dy * dt
            let floor = ground - Self.ballR
            if b.y >= floor {
                b.y = floor
                ballV.dy = abs(ballV.dy) < 60 ? 0 : -ballV.dy * 0.55
                ballV.dx *= 0.82
            }
            if b.x < Self.ballR { b.x = Self.ballR; ballV.dx = abs(ballV.dx) * 0.7 }
            if b.x > size.width - Self.ballR { b.x = size.width - Self.ballR; ballV.dx = -abs(ballV.dx) * 0.7 }
            if b.y >= floor - 0.5 { ballV.dx *= (1 - 2.5 * dt) }
            ball = b
        }

        // Pet brain
        var speed: CGFloat = 0
        switch mode {
        case .wander:
            if food != nil { mode = .goEat }        // leftover food (e.g. a throw interrupted eating)
            if date >= nextDecision {
                nextDecision = date.addingTimeInterval(Double.random(in: 1.5...4))
                targetX = Bool.random() ? petX : CGFloat.random(in: petW / 2...(size.width - petW / 2))
            }
            speed = 45
        case .chase:
            if let b = ball {
                targetX = b.x
                speed = 170
                let onGround = b.y >= ground - Self.ballR - 3
                if abs(b.x - petX) < petW * 0.35 && onGround {
                    mode = .carry
                    fetches += 1
                    targetX = max(petW / 2, min(size.width - petW / 2, throwX))
                }
            } else { mode = .wander }
        case .carry:
            targetX = max(petW / 2, min(size.width - petW / 2, throwX))
            speed = 110
            if abs(targetX - petX) < 2 {
                ball = CGPoint(x: petX + (facingLeft ? -petW * 0.45 : petW * 0.45), y: ground - Self.ballR)
                ballV = .zero
                mode = .celebrate
                celebrateUntil = date.addingTimeInterval(1.2)
            }
        case .celebrate:
            if date >= celebrateUntil { mode = .wander; ball = nil }
        case .goEat:
            if let f = food {
                targetX = f.x + (f.x > petX ? -petW * 0.4 : petW * 0.4)
                speed = 120
                if abs(targetX - petX) < 2 && f.y >= ground - 6 {
                    facingLeft = f.x < petX
                    mode = .eating
                    nextBite = date
                }
            } else { mode = .wander }
        case .eating:
            if date >= nextBite, let f = food {
                bites -= 1
                spawnCrumbs(at: CGPoint(x: f.x, y: ground - 8))
                nextBite = date.addingTimeInterval(0.55)
                if bites <= 0 {
                    food = nil
                    spawnHeart(); spawnHeart(delay: 0.2)
                    mode = .celebrate
                    celebrateUntil = date.addingTimeInterval(0.9)
                }
            }
        case .petted:
            if date >= modeUntil { mode = .wander }
        }

        // Food falls to the ground
        if var f = food, f.y < ground - 6 {
            foodV += 900 * dt
            f.y = min(ground - 6, f.y + foodV * dt)
            food = f
        }
        // Particles
        particles = particles.compactMap { var q = $0
            q.life -= Double(dt)
            guard q.life > 0 else { return nil }
            if q.heart { q.p.y += q.v.dy * dt; q.p.x += sin(q.life * 6) * 0.4 }
            else { q.v.dy += 700 * dt; q.p.x += q.v.dx * dt; q.p.y = min(ground - 1, q.p.y + q.v.dy * dt) }
            return q
        }

        let dx = targetX - petX
        moving = abs(dx) > 1 && ![.celebrate, .eating, .petted].contains(mode)
        if moving {
            facingLeft = dx < 0
            petX += max(-speed * dt, min(speed * dt, dx))
        }
        let tt = date.timeIntervalSinceReferenceDate
        switch mode {
        case .celebrate: hop = CGFloat(abs(sin(tt * 10))) * 10
        case .eating: hop = CGFloat(abs(sin(tt * 14))) * 3          // munching nod
        case .petted: hop = CGFloat(abs(sin(tt * 7))) * 2           // happy wiggle
        default: hop = 0
        }
        if mode == .carry, var b = ball {   // ball in the mouth
            b = CGPoint(x: petX + (facingLeft ? -petW * 0.42 : petW * 0.42), y: ground - petH * 0.55 - hop)
            ball = b
        }
    }

    func draw(_ gc: inout GraphicsContext, size: CGSize, look: PetLook) {
        // Ground line
        gc.fill(Path(CGRect(x: 0, y: ground, width: size.width, height: 1)), with: .color(.white.opacity(0.12)))

        let t = Date.now.timeIntervalSinceReferenceDate
        let fast = mode == .chase || mode == .carry || mode == .goEat
        let frame: PixelPet.Frame = moving ? (Int(t * (fast ? 10 : 6)) % 2 == 0 ? .walkA : .walkB) : .sit
        let origin = CGPoint(x: (petX - petW / 2).rounded(), y: (ground - petH - hop).rounded())
        PixelPet.draw(&gc, species: look.species, color: look.color, frame: frame,
                      eyesClosed: [.celebrate, .petted, .eating].contains(mode), origin: origin,
                      pixel: Self.pixel, facingLeft: facingLeft)

        if let b = ball { drawBall(&gc, at: b) }
        if let f = food { drawSprite(&gc, Self.carrot(bites: bites), center: f, pixel: 2) }
        if mode == .petted {
            let pat = CGFloat(abs(sin(t * 8))) * 6
            drawSprite(&gc, Self.hand, center: CGPoint(x: petX, y: origin.y - 10 + pat), pixel: 2)
        }
        for q in particles {
            if q.heart {
                var ctx = gc
                ctx.opacity = min(1, q.life)
                drawSprite(&ctx, Self.heart, center: q.p, pixel: 2)
            } else {
                gc.fill(Path(CGRect(x: q.p.x, y: q.p.y, width: 2, height: 2)), with: .color(Color(hex: "FF9F3A")))
            }
        }
    }

    // MARK: Small pixel sprites (O orange, G green, R red/pink, W white, S skin, K outline)

    static let heart = [".RR.RR.", "RRRRRRR", "RRRRRRR", ".RRRRR.", "..RRR..", "...R..."]
    static let hand = ["..K.K.K..", ".KSKSKSK.", ".KSSSSSKK", "KSSSSSSSK", "KSSSSSSK.", ".KSSSSK..", "..KKKK..."]
    static func carrot(bites: Int) -> [String] {
        let full = ["...GG..", "..GGG..", "..OOO..", "..OOO..", "...OO..", "...OO..", "....O.."]
        return Array(full.dropLast(max(0, 3 - bites) * 2))   // shrinks a bit per bite
    }

    private func drawSprite(_ gc: inout GraphicsContext, _ rows: [String], center: CGPoint, pixel p: CGFloat) {
        let w = CGFloat(rows.map(\.count).max() ?? 0) * p, h = CGFloat(rows.count) * p
        var paths: [Character: Path] = [:]
        for (y, row) in rows.enumerated() {
            for (x, ch) in row.enumerated() where ch != "." {
                paths[ch, default: Path()].addRect(CGRect(x: center.x - w / 2 + CGFloat(x) * p,
                                                          y: center.y - h / 2 + CGFloat(y) * p, width: p, height: p))
            }
        }
        let colors: [Character: Color] = ["O": Color(hex: "FF9F3A"), "G": Color(hex: "4CC66A"), "R": Color(hex: "FF5C8A"),
                                          "W": .white, "S": Color(hex: "FFD3B0"), "K": Color(red: 0.1, green: 0.1, blue: 0.14)]
        for (ch, path) in paths { gc.fill(path, with: .color(colors[ch] ?? .white)) }
    }

    /// Pixel tennis ball (yellow-green with a white seam).
    private func drawBall(_ gc: inout GraphicsContext, at c: CGPoint) {
        let p: CGFloat = 2
        let rows = ["..YYY..", ".YYWYY.", "YYWYYYY", "YWYYYWY", "YYYYWYY", ".YYWYY.", "..YYY.."]
        var yellow = Path(), white = Path()
        for (y, row) in rows.enumerated() {
            for (x, ch) in row.enumerated() where ch != "." {
                let r = CGRect(x: c.x - 7 + CGFloat(x) * p, y: c.y - 7 + CGFloat(y) * p, width: p, height: p)
                if ch == "W" { white.addRect(r) } else { yellow.addRect(r) }
            }
        }
        gc.fill(yellow, with: .color(Color(hex: "D7F15A")))
        gc.fill(white, with: .color(.white))
    }
}

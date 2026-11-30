import SwiftUI

// Goble Pro → More games. Same rules as Runner: Canvas + TimelineView ≤ 30 fps,
// paused when not running, nothing ticks while the Play page is hidden.

// MARK: - Catch: move with the cursor, catch carrots, dodge rocks. 3 lives.

struct CatchGameView: View {
    var look: PetLook
    let onGameOver: (Int) -> Void
    @State private var game = CatchGame()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / Motion.spriteFPS, paused: !game.running)) { ctx in
            Canvas { gc, size in
                game.look = look
                game.step(to: ctx.date, size: size)
                game.draw(&gc, size)
            }
        }
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            if case .active(let p) = phase { game.targetX = p.x }
        }
        .onTapGesture { if !game.running { game.restart() } }
        .onChange(of: game.lastScore) { _, s in if let s { onGameOver(s) } }
        .onDisappear { game.running = false }
        .accessibilityLabel("Catch game. Move the cursor to catch carrots and avoid rocks.")
    }
}

@Observable
@MainActor
final class CatchGame {
    var running = false
    var lastScore: Int?

    private struct Drop { var x: CGFloat; var y: CGFloat; var rock: Bool }

    @ObservationIgnored var targetX: CGFloat = 0
    @ObservationIgnored var look: PetLook = .default
    @ObservationIgnored private var x: CGFloat = 0
    @ObservationIgnored private var drops: [Drop] = []
    @ObservationIgnored private var lastDate: Date?
    @ObservationIgnored private var spawn: CGFloat = 0
    @ObservationIgnored private var speed: CGFloat = 70
    @ObservationIgnored private var score = 0
    @ObservationIgnored private var lives = 3
    @ObservationIgnored private var flash: CGFloat = 0

    func restart() {
        drops = []; lastDate = nil; spawn = 0; speed = 70; score = 0; lives = 3; lastScore = nil
        running = true
    }

    func step(to date: Date, size: CGSize) {
        guard running else { return }
        let dt = CGFloat(min(date.timeIntervalSince(lastDate ?? date), 1 / 15))
        lastDate = date
        if x == 0 { x = size.width / 2 }
        x += (min(max(targetX, 16), size.width - 16) - x) * min(1, dt * 12)     // eased follow
        speed += 3 * dt
        flash = max(0, flash - dt * 3)
        spawn -= dt
        if spawn <= 0 {
            drops.append(Drop(x: .random(in: 14...(size.width - 14)), y: -10, rock: Double.random(in: 0...1) < 0.28))
            spawn = .random(in: 0.45...0.9) * 70 / speed
        }
        let ground = size.height - 8
        var kept: [Drop] = []
        for var d in drops {
            d.y += speed * dt
            let caught = d.y > ground - 30 && d.y < ground - 6 && abs(d.x - x) < 18
            if caught {
                if d.rock { lives -= 1; flash = 1 } else { score += 1 }
                continue
            }
            if d.y < size.height + 10 { kept.append(d) }
        }
        drops = kept
        if lives <= 0 {
            running = false
            lastScore = score
        }
    }

    func draw(_ gc: inout GraphicsContext, _ size: CGSize) {
        let ground = size.height - 8
        gc.fill(Path(CGRect(x: 0, y: ground, width: size.width, height: 1)), with: .color(.white.opacity(0.2)))
        for d in drops {
            if d.rock {
                gc.fill(Path(ellipseIn: CGRect(x: d.x - 6, y: d.y - 6, width: 12, height: 11)), with: .color(.white.opacity(0.55)))
            } else {
                var carrot = Path()
                carrot.move(to: CGPoint(x: d.x - 5, y: d.y - 6))
                carrot.addLine(to: CGPoint(x: d.x + 5, y: d.y - 6))
                carrot.addLine(to: CGPoint(x: d.x, y: d.y + 8))
                carrot.closeSubpath()
                gc.fill(carrot, with: .color(Color(hex: "FF9F3A")))
                gc.fill(Path(CGRect(x: d.x - 1.5, y: d.y - 10, width: 3, height: 4)), with: .color(Tokens.Color.accentGreen))
            }
        }
        let px: CGFloat = 2
        let w = CGFloat(PixelPet.width) * px
        var pet = gc
        if flash > 0 { pet.opacity = 0.4 + 0.6 * (1 - flash) }
        PixelPet.draw(&pet, look: look, frame: running ? (Int(x / 10) % 2 == 0 ? .walkA : .walkB) : .sit,
                      eyesClosed: false, origin: CGPoint(x: x - w / 2, y: ground - CGFloat(PixelPet.height) * px),
                      pixel: px, facingLeft: targetX < x)
        gc.draw(Text("\(score)").font(Tokens.Typography.timecode).foregroundColor(Tokens.Color.text),
                at: CGPoint(x: size.width - 24, y: 12))
        gc.draw(Text(String(repeating: "♥", count: max(0, lives))).font(.system(size: 10)).foregroundColor(Color(hex: "FF8CA6")),
                at: CGPoint(x: 24, y: 12))
        if !running {
            gc.draw(Text(lastScore == nil ? "Click to start · move to catch 🥕, dodge rocks" : "Game over · click to retry")
                .font(Tokens.Typography.caption).foregroundColor(Tokens.Color.textSecondary),
                    at: CGPoint(x: size.width / 2, y: size.height / 2 - 10))
        }
    }
}

// MARK: - Hop: click to flap through the gaps.

struct HopGameView: View {
    var look: PetLook
    let onGameOver: (Int) -> Void
    @State private var game = HopGame()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / Motion.spriteFPS, paused: !game.running)) { ctx in
            Canvas { gc, size in
                game.look = look
                game.step(to: ctx.date, size: size)
                game.draw(&gc, size)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { if game.running { game.flap() } else { game.restart() } }
        .onChange(of: game.lastScore) { _, s in if let s { onGameOver(s) } }
        .onDisappear { game.running = false }
        .accessibilityLabel("Hop game. Click to flap through the gaps.")
    }
}

@Observable
@MainActor
final class HopGame {
    var running = false
    var lastScore: Int?

    private struct Gate { var x: CGFloat; var gapY: CGFloat; var passed = false }

    @ObservationIgnored var look: PetLook = .default
    @ObservationIgnored private var y: CGFloat = 0
    @ObservationIgnored private var vy: CGFloat = 0
    @ObservationIgnored private var gates: [Gate] = []
    @ObservationIgnored private var lastDate: Date?
    @ObservationIgnored private var score = 0

    private let petX: CGFloat = 70
    private let gap: CGFloat = 62
    private let gateWidth: CGFloat = 18
    private let speed: CGFloat = 120

    func restart() {
        y = 0; vy = 0; gates = []; lastDate = nil; score = 0; lastScore = nil
        running = true
    }

    func flap() { vy = -210 }

    func step(to date: Date, size: CGSize) {
        guard running else { return }
        let dt = CGFloat(min(date.timeIntervalSince(lastDate ?? date), 1 / 15))
        lastDate = date
        if y == 0 { y = size.height / 2 }
        vy += 620 * dt
        y += vy * dt
        if gates.isEmpty || (gates.last?.x ?? 0) < size.width - 150 {
            gates.append(Gate(x: size.width + 10, gapY: .random(in: (gap / 2 + 8)...(size.height - gap / 2 - 8))))
        }
        for i in gates.indices {
            gates[i].x -= speed * dt
            if !gates[i].passed && gates[i].x + gateWidth < petX - 12 { gates[i].passed = true; score += 1 }
        }
        gates.removeAll { $0.x < -gateWidth }
        let hitWall = y < 8 || y > size.height - 8
        let hitGate = gates.contains { g in
            g.x < petX + 12 && g.x + gateWidth > petX - 12 && abs(y - g.gapY) > gap / 2 - 10
        }
        if hitWall || hitGate {
            running = false
            lastScore = score
        }
    }

    func draw(_ gc: inout GraphicsContext, _ size: CGSize) {
        for g in gates {
            let top = CGRect(x: g.x, y: 0, width: gateWidth, height: g.gapY - gap / 2)
            let bottom = CGRect(x: g.x, y: g.gapY + gap / 2, width: gateWidth, height: size.height - g.gapY - gap / 2)
            for r in [top, bottom] {
                gc.fill(Path(roundedRect: r, cornerRadius: 4), with: .color(.white.opacity(0.7)))
            }
        }
        let px: CGFloat = 1.6
        let h = CGFloat(PixelPet.height) * px, w = CGFloat(PixelPet.width) * px
        PixelPet.draw(&gc, look: look, frame: vy < 0 ? .walkA : .walkB, eyesClosed: !running && lastScore != nil,
                      origin: CGPoint(x: petX - w / 2, y: (y == 0 ? size.height / 2 : y) - h / 2), pixel: px, facingLeft: false)
        gc.draw(Text("\(score)").font(Tokens.Typography.timecode).foregroundColor(Tokens.Color.text),
                at: CGPoint(x: size.width - 24, y: 12))
        if !running {
            gc.draw(Text(lastScore == nil ? "Click to start · click to hop" : "Game over · click to retry")
                .font(Tokens.Typography.caption).foregroundColor(Tokens.Color.textSecondary),
                    at: CGPoint(x: size.width / 2, y: size.height / 2 - 10))
        }
    }
}

import SwiftUI

/// Brain for the pet that lives on the menu bar left of the closed notch.
///   • cursor over its strip → wakes, walks to the cursor, looks at it
///   • click it → happy hop + hearts (counts as petting)
///   • something live (music, timer…) → wanders
///   • otherwise → walks back next to the notch and naps; the animation then STOPS (0 % CPU)
@Observable
@MainActor
final class MenuBarPetBrain {
    /// Drives the TimelineView's pause: false = still frame.
    private(set) var active = false
    /// Cursor x inside the strip (local points), nil when the cursor isn't there.
    var cursorX: CGFloat? { didSet { if cursorX != nil { wake() } } }

    // Simulation (not observed: changes every frame)
    @ObservationIgnored private(set) var x: CGFloat = .nan
    @ObservationIgnored private(set) var facingLeft = false
    @ObservationIgnored private var moving = false
    @ObservationIgnored private var last: Date?
    @ObservationIgnored private var pettedAt = Date.distantPast
    @ObservationIgnored private var hearts: [(p: CGPoint, life: Double)] = []
    @ObservationIgnored private var wanderTarget: CGFloat?
    /// While something is live the pet wanders in short bursts: walk somewhere, then stand
    /// still (clock stopped, 0 % CPU) for a few seconds. Continuous 15 fps for a whole album
    /// was the main idle CPU cost.
    @ObservationIgnored private var restTask: Task<Void, Never>?

    let size = Tokens.Pet.menuBarSize
    var pixel: CGFloat { size / CGFloat(PixelPet.height) }
    var spriteW: CGFloat { pixel * CGFloat(PixelPet.width) }

    func wake() {
        restTask?.cancel(); restTask = nil
        if !active { active = true; last = nil }
    }

    private func restThenWander() {
        active = false
        restTask?.cancel()
        restTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Double.random(in: 6...14)))
            guard !Task.isCancelled else { return }
            self?.wanderTarget = nil
            self?.wake()
        }
    }

    func pat() {
        pettedAt = .now
        for i in 0..<3 {
            hearts.append((CGPoint(x: x + spriteW / 2 + CGFloat(i - 1) * 6, y: 4), 1.0 + Double(i) * 0.2))
        }
        wake()
    }

    /// Is a point (strip-local x) on the sprite itself? Used to accept clicks only there.
    func hitsSprite(localX: CGFloat) -> Bool {
        !x.isNaN && localX >= x - 2 && localX <= x + spriteW + 2
    }

    func step(_ date: Date, width: CGFloat, live: Bool) {
        let rest = max(0, width - spriteW)
        if x.isNaN { x = rest }
        let dt = CGFloat(min(date.timeIntervalSince(last ?? date), 1 / 10))
        last = date

        let target: CGFloat
        var speed: CGFloat = 40
        if let c = cursorX {
            target = max(0, min(rest, c - spriteW / 2))
            speed = 70
        } else if live {
            if wanderTarget == nil {
                wanderTarget = CGFloat.random(in: 0...rest)
            }
            target = wanderTarget ?? rest
        } else {
            target = rest
        }

        let dx = target - x
        moving = abs(dx) > 0.5
        if moving {
            facingLeft = dx < 0
            x += max(-speed * dt, min(speed * dt, dx))
        } else if let c = cursorX {
            facingLeft = c < x + spriteW / 2       // look at the cursor
        } else {
            facingLeft = false                      // face the notch while resting
        }

        hearts = hearts.compactMap { h in
            let life = h.life - Double(dt)
            return life > 0 ? (CGPoint(x: h.p.x, y: h.p.y - 10 * dt), life) : nil
        }

        // Settle: idle, at rest, nothing to animate → stop the clock.
        let recentlyPetted = date.timeIntervalSince(pettedAt) < 1.2
        let calm = cursorX == nil && !moving && hearts.isEmpty && !recentlyPetted
        if calm && !live {
            active = false                       // home and napping
        } else if calm && live {
            restThenWander()                     // reached the spot: pause, then wander again
        }
    }

    // MARK: Agent Island (Pro): glow while an agent works, "!" when one needs you

    private var spriteRect: CGRect {
        CGRect(x: (x.isNaN ? 0 : x).rounded(), y: 0, width: spriteW, height: size)
    }

    func drawAgentGlow(_ gc: inout GraphicsContext, size sz: CGSize, signal: PetAgentSignal) {
        guard signal != .none, !x.isNaN else { return }
        let r = spriteRect.offsetBy(dx: 0, dy: sz.height - size)
        let color: Color = signal == .asking ? Tokens.Color.meetingDot : ProBadge.honey
        let center = CGPoint(x: r.midX, y: r.midY)
        let radius = max(r.width, r.height) * 0.85
        gc.fill(Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius * 0.7,
                                        width: radius * 2, height: radius * 1.4)),
                with: .radialGradient(Gradient(colors: [color.opacity(0.45), color.opacity(0)]),
                                      center: center, startRadius: 0, endRadius: radius))
    }

    func drawAgentBadge(_ gc: inout GraphicsContext, size sz: CGSize, signal: PetAgentSignal) {
        guard signal == .asking, !x.isNaN else { return }
        let r = spriteRect.offsetBy(dx: 0, dy: sz.height - size)
        let mark = Text("!").font(.system(size: 9, weight: .black, design: .rounded))
            .foregroundColor(Tokens.Color.meetingDot)
        gc.draw(mark, at: CGPoint(x: min(r.maxX + 2, sz.width - 3), y: r.minY + 3))
    }

    func draw(_ gc: inout GraphicsContext, size sz: CGSize, look: PetLook, date: Date) {
        if x.isNaN { x = max(0, sz.width - spriteW) }   // first frame: rest next to the notch
        let t = date.timeIntervalSinceReferenceDate
        let petted = date.timeIntervalSince(pettedAt) < 1.2
        let napping = !active
        let hop: CGFloat = petted ? CGFloat(abs(sin(t * 10))) * 3 : 0
        let frame: PixelPet.Frame = moving ? (Int(t * 8) % 2 == 0 ? .walkA : .walkB) : .sit
        let blink = !napping && fmod(t, 4.2) < 0.15
        let origin = CGPoint(x: (x.isNaN ? 0 : x).rounded(), y: sz.height - size - hop)
        PixelPet.draw(&gc, look: look, frame: frame,
                      eyesClosed: napping || petted || blink, origin: origin, pixel: pixel, facingLeft: facingLeft)

        if napping {
            let z = Text("z").font(.system(size: 8, weight: .heavy, design: .monospaced))
                .foregroundColor(.white.opacity(0.6))
            gc.draw(z, at: CGPoint(x: min(origin.x + spriteW + 1, sz.width - 3), y: origin.y + 2))
        }
        for h in hearts {
            var c = gc
            c.opacity = min(1, h.life)
            let p: CGFloat = 1
            let rows = [".RR.RR.", "RRRRRRR", ".RRRRR.", "..RRR..", "...R..."]
            var path = Path()
            for (yy, row) in rows.enumerated() {
                for (xx, ch) in row.enumerated() where ch == "R" {
                    path.addRect(CGRect(x: h.p.x - 3.5 + CGFloat(xx) * p, y: h.p.y + CGFloat(yy) * p, width: p, height: p))
                }
            }
            c.fill(path, with: .color(Color(hex: "FF5C8A")))
        }
    }
}

/// What Agent Island wants the pet to show (Goble Pro). Drawn as a still overlay, so it
/// costs nothing while the pet naps.
enum PetAgentSignal: Equatable { case none, working, asking }

/// The view: a TimelineView that runs only while the brain is active.
struct MenuBarPetView: View {
    let brain: MenuBarPetBrain
    let look: PetLook
    let live: Bool
    var agent: PetAgentSignal = .none
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let running = brain.active && !reduceMotion && !EnergyMonitor.shared.saving
        TimelineView(.animation(minimumInterval: 1 / 12, paused: !running)) { ctx in
            Canvas { gc, size in
                if running { brain.step(ctx.date, width: size.width, live: live) }
                brain.drawAgentGlow(&gc, size: size, signal: agent)
                brain.draw(&gc, size: size, look: look, date: ctx.date)
                brain.drawAgentBadge(&gc, size: size, signal: agent)
            }
        }
        .onChange(of: live) { _, isLive in if isLive { brain.wake() } }
        .onChange(of: agent) { _, s in if s == .asking { brain.pat() } }   // a happy hop to get your attention
        .accessibilityLabel("\(look.species.title), click to pet")
    }
}

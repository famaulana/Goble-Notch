import SwiftUI

/// Liquid-glass motion for the notch: a short "pulse" after each state change.
///   open   → the body drops down like a glass droplet (bottom sags, overshoots, settles),
///            a refractive ring spreads from the camera, a light sheen sweeps the rim
///   close  → the body pulls up into the notch (negative sag)
///   ears   → small squish when a live activity takes the ears
/// Everything is a pure function of time since the pulse started, drawn by a TimelineView
/// that runs ONLY for `duration` (then paused → 0 % CPU). Reduce Motion disables it.
struct LiquidPulse: Equatable {
    enum Kind { case open, close, ears }
    var kind: Kind
    var start: Date

    static let duration: TimeInterval = 0.75

    struct Values {
        var sag: CGFloat = 0        // pt, bottom-edge bow
        var ripple: CGFloat = 0     // 0…1 refractive ring progress (0 or 1 = off)
        var sheen: CGFloat = -1     // −1 off, 0…1 sweep position along the rim
    }

    /// `scale` from Settings → Look → Motion (0 off, 0.5 subtle, 1 full).
    func values(at date: Date, scale: CGFloat = 1) -> Values {
        let v = rawValues(at: date)
        guard scale < 1 else { return v }
        return Values(sag: v.sag * scale, ripple: scale >= 0.5 ? v.ripple : 0, sheen: v.sheen)
    }

    private func rawValues(at date: Date) -> Values {
        let t = date.timeIntervalSince(start)
        guard t >= 0, t < Self.duration else { return Values() }
        // Damped spring: A · e^(−kt) · sin(ωt)
        func wobble(_ a: Double, k: Double = 7, w: Double = 17) -> CGFloat { CGFloat(a * exp(-k * t) * sin(w * t)) }
        switch kind {
        case .open:
            return Values(sag: wobble(18),
                          ripple: CGFloat(min(1, t / 0.55)),
                          sheen: t > 0.12 ? CGFloat(min(1, (t - 0.12) / 0.5)) : -1)
        case .close:
            return Values(sag: wobble(-9, k: 9))
        case .ears:
            return Values(sag: wobble(4, k: 10, w: 22))
        }
    }

    func isRunning(at date: Date) -> Bool { date.timeIntervalSince(start) < Self.duration }
}

/// A ring of refracted light expanding from the camera (top-centre): a soft white core with
/// slightly offset red / blue rings for a chromatic-fringe look. Pure SwiftUI Canvas, so it
/// works over any content (including AppKit-backed controls), drawn only during the pulse.
struct LiquidRing: View {
    var progress: CGFloat

    var body: some View {
        Canvas { gc, size in
            let origin = CGPoint(x: size.width / 2, y: 0)
            let maxR = hypot(size.width / 2, size.height)
            let r = progress * maxR * 1.1
            let fade = Double((1 - progress) * (1 - progress))
            guard r > 2, fade > 0.01 else { return }

            func ring(_ radius: CGFloat, _ color: Color, _ width: CGFloat, _ opacity: Double) {
                let rect = CGRect(x: origin.x - radius, y: origin.y - radius, width: radius * 2, height: radius * 2)
                gc.stroke(Path(ellipseIn: rect), with: .color(color.opacity(opacity * fade)), lineWidth: width)
            }
            gc.blendMode = .plusLighter
            var soft = gc
            soft.addFilter(.blur(radius: 7))
            func softRing(_ radius: CGFloat, _ color: Color, _ opacity: Double) {
                let rect = CGRect(x: origin.x - radius, y: origin.y - radius, width: radius * 2, height: radius * 2)
                soft.stroke(Path(ellipseIn: rect), with: .color(color.opacity(opacity * fade)), lineWidth: 14)
            }
            softRing(r + 4, Color(red: 1, green: 0.25, blue: 0.45), 0.22)    // red/pink outer fringe
            softRing(r - 4, Color(red: 0.2, green: 0.55, blue: 1), 0.22)     // blue inner fringe
            softRing(r, .white, 0.16)
            ring(r, .white, 1.2, 0.55)                                       // crisp specular edge
        }
        .accessibilityHidden(true)
    }
}

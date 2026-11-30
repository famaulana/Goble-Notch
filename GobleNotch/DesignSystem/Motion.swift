import AppKit
import SwiftUI

/// One spring everywhere. Springs stay smooth when interrupted (cursor in/out fast),
/// which duration-based curves don't.
extension Animation {
    /// Open/close, ear ↔ body morph. Matches architecture-performance.md §3.
    static let notch = Animation.spring(duration: 0.42, bounce: 0.22)
    /// Small state changes inside the body (hover circles, toggles).
    static let notchQuick = Animation.spring(duration: 0.26, bounce: 0.12)
    /// Horizontal page slide.
    static let page = Animation.spring(duration: 0.36, bounce: 0.10)
    /// Shake-to-Act bubble pop and the 1.12× hover overshoot.
    static let zonePop = Animation.spring(duration: 0.40, bounce: 0.45)
    /// Glass pieces budding out of the notch.
    static let bud = Animation.spring(duration: 0.50, bounce: 0.28)
}

enum Motion {
    /// Close grace period: prevents flicker when the cursor grazes the edge.
    static let closeGrace: Duration = .milliseconds(180)
    /// Staggered bubble entrance.
    static let bubbleStagger: Double = 0.03
    static let hoverScale: CGFloat = 1.12
    /// Pets / games never need more than this.
    static let spriteFPS: Double = 30

    /// Reduce Motion swaps every spring for a short fade-like ease.
    static func resolve(_ animation: Animation, reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeOut(duration: 0.15) : animation
    }
}

extension View {
    /// `withAnimation`-style modifier that respects Reduce Motion.
    func notchAnimation<V: Equatable>(_ animation: Animation = .notch, value: V) -> some View {
        modifier(ReduceMotionAnimation(animation: animation, value: value))
    }
}

private struct ReduceMotionAnimation<V: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let animation: Animation
    let value: V
    func body(content: Content) -> some View {
        content.animation(Motion.resolve(animation, reduceMotion: reduceMotion), value: value)
    }
}

/// Use from non-View code (view models).
@MainActor
func withNotchAnimation(_ animation: Animation = .notch, _ body: () -> Void) {
    let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    withAnimation(Motion.resolve(animation, reduceMotion: reduce), body)
}

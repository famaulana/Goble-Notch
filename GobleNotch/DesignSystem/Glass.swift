import AppKit
import SwiftUI

// MARK: - Open body: smoked glass

// The open body's glass is drawn in NotchRootView.glassBody(_:) with SwiftUI materials /
// `.glassEffect(in: NotchShape)`, so it always follows the animated shape exactly.

/// Black → clear overlay so the top ~30 pt is solid black and fades into glass by ~100 pt.
/// `openness` 0 = fully black (closed), 1 = open fade. Animatable via the parent's spring.
struct AnchorFade: View, Animatable {
    var openness: CGFloat
    var height: CGFloat

    var animatableData: CGFloat {
        get { openness }
        set { openness = newValue }
    }

    var body: some View {
        let solid = Tokens.Glass.solidTop / max(height, 1)
        let fade = Tokens.Glass.fadeEnd / max(height, 1)
        // As openness → 0 both stops slide to 1, so the whole body is black.
        let s = solid + (1 - solid) * (1 - openness)
        let f = fade + (1 - fade) * (1 - openness)
        LinearGradient(stops: [
            .init(color: .black, location: 0),
            .init(color: .black, location: min(s, 0.999)),
            .init(color: Tokens.Color.smokedTintTop, location: min(max(f, s + 0.0005), 0.9995)),
            .init(color: Tokens.Color.smokedTint, location: 1),
        ], startPoint: .top, endPoint: .bottom)
    }
}

/// 1 px edge that fades in from transparent at the top to ~35 % white at the bottom.
struct GlassEdge<S: Shape>: View {
    var shape: S
    /// −1 = off; 0…1 = position of a bright highlight sweeping left → right along the rim.
    var sheen: CGFloat = -1

    var body: some View {
        ZStack {
            shape.stroke(
                LinearGradient(colors: [.white.opacity(0), .white.opacity(Tokens.Glass.edgeMaxOpacity)],
                               startPoint: .top, endPoint: .bottom),
                lineWidth: 1)
            if sheen >= 0 {
                let c = Double(sheen) * 1.4 - 0.2              // travels a bit past both ends
                let fade = 1 - Double(sheen)
                shape.stroke(
                    LinearGradient(stops: [
                        .init(color: .white.opacity(0), location: max(0, min(1, c - 0.12))),
                        .init(color: .white.opacity(0.9 * fade), location: max(0, min(1, c))),
                        .init(color: .white.opacity(0), location: max(0, min(1, c + 0.12))),
                    ], startPoint: .leading, endPoint: .trailing),
                    lineWidth: 1.5)
                    .blendMode(.plusLighter)
            }
        }
    }
}

// MARK: - Floating pieces: toasts, hidden-icons bar, shelf drag-out pill

extension View {
    /// Smoked glass for small, fixed-size floating pieces.
    func smokedGlass<S: InsettableShape>(in shape: S) -> some View {
        modifier(SmokedGlassModifier(shape: shape))
    }

    /// Glass-on-glass inner card (Today page).
    func glassCard() -> some View {
        let shape = RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous)
        return self
            .background(shape.fill(Tokens.Color.cardFill))
            .overlay(shape.strokeBorder(Tokens.Color.cardRing, lineWidth: 1))
            .overlay(alignment: .top) {
                shape.strokeBorder(
                    LinearGradient(colors: [Tokens.Color.cardHighlight, .clear], startPoint: .top, endPoint: .center),
                    lineWidth: 1)
            }
    }
}

private struct SmokedGlassModifier<S: InsettableShape>: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let shape: S

    func body(content: Content) -> some View {
        if reduceTransparency {
            content.background(shape.fill(Tokens.Color.solidBody))
        } else {
            glass(content)
                .overlay(shape.strokeBorder(
                    LinearGradient(colors: [.white.opacity(Tokens.Glass.topHighlightOpacity), .white.opacity(0.06)],
                                   startPoint: .top, endPoint: .bottom), lineWidth: 1))
                .shadow(color: .black.opacity(0.45), radius: 16, y: 10)
        }
    }

    @ViewBuilder
    private func glass(_ content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            content.glassEffect(.regular.tint(.black.opacity(0.45)).interactive(), in: shape)
        } else {
            legacy(content)
        }
        #else
        legacy(content)
        #endif
    }

    private func legacy(_ content: Content) -> some View {
        content
            .background(Tokens.Color.smokedTint, in: shape)
            .background(.ultraThinMaterial, in: shape)
    }
}

// MARK: - Shake-to-Act lens bubbles: clear glass, refraction at the rim

extension View {
    /// Clear lens glass. `hovered` adds blue tint, pink glow pooling at the bottom
    /// inner edge and the 1.12× springy scale.
    func lensGlass(hovered: Bool) -> some View {
        modifier(LensGlassModifier(hovered: hovered))
    }
}

private struct LensGlassModifier: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let hovered: Bool

    func body(content: Content) -> some View {
        let circle = Circle()
        return lens(content, circle)
            // Hover tint + pink glow pooling at the bottom inner edge
            .overlay {
                ZStack {
                    circle.fill(Tokens.Color.accentBlue.opacity(hovered ? 0.22 : 0))
                    circle.fill(RadialGradient(
                        colors: [Tokens.Color.accentPink.opacity(hovered ? 0.55 : 0), .clear],
                        center: .init(x: 0.5, y: 1.0), startRadius: 0, endRadius: Tokens.Size.lensBubble * 0.55))
                }
                .allowsHitTesting(false)
            }
            // Specular rim: bright top-left, faint bottom-right
            .overlay {
                circle.strokeBorder(
                    AngularGradient(stops: [
                        .init(color: .white.opacity(0.85), location: 0.55),
                        .init(color: .white.opacity(0.15), location: 0.80),
                        .init(color: .white.opacity(0.10), location: 0.05),
                        .init(color: .white.opacity(0.85), location: 0.38),
                    ].sorted { $0.location < $1.location }, center: .center),
                    lineWidth: 1.5)
                .modifier(ChromaticRim(active: !reduceTransparency))
            }
            .shadow(color: .black.opacity(0.45), radius: 15, y: 12)
            .scaleEffect(hovered && !reduceMotion ? Motion.hoverScale : 1)
            .animation(Motion.resolve(.zonePop, reduceMotion: reduceMotion), value: hovered)
    }

    @ViewBuilder
    private func lens(_ content: Content, _ circle: Circle) -> some View {
        if reduceTransparency {
            content.background(circle.fill(Tokens.Color.solidBody))
        } else {
            #if compiler(>=6.2)
            if #available(macOS 26.0, *) {
                // System refraction of what's behind the window. This is the only way to bend
                // *other apps'* pixels; a custom shader can only see our own layer.
                content.glassEffect(.clear.interactive(), in: circle)
            } else {
                content.background(.ultraThinMaterial, in: circle)
                    .background(circle.fill(.white.opacity(Tokens.Glass.lensCenterTint)))
            }
            #else
            content.background(.ultraThinMaterial, in: circle)
                .background(circle.fill(.white.opacity(Tokens.Glass.lensCenterTint)))
            #endif
        }
    }
}

/// Splits R/G/B of the rim layer by slightly different radial offsets → thin rainbow fringe.
/// Runs only while the shake menu is visible (bubbles exist only then).
private struct ChromaticRim: ViewModifier {
    let active: Bool
    func body(content: Content) -> some View {
        if active {
            content.visualEffect { view, proxy in
                view.layerEffect(
                    ShaderLibrary.lensRim(.float2(proxy.size), .float(5.0), .float(1.5)),
                    maxSampleOffset: CGSize(width: 8, height: 8))
            }
        } else {
            content
        }
    }
}

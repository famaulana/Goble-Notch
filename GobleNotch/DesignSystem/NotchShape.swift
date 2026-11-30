import SwiftUI

/// Notch silhouette: concave shoulders where it meets the top edge, rounded bottom, and an
/// optional small "chin" tab under the centre (Pip's spot). Every dimension is animatable,
/// so closed ↔ open is one morph (the chin shrinks to 0 while the body grows).
/// Drawn centred horizontally in its rect, anchored to the top.
struct NotchShape: Shape {
    var width: CGFloat
    var height: CGFloat
    var bottomRadius: CGFloat
    var shoulderRadius: CGFloat
    var chinWidth: CGFloat = 0
    var chinHeight: CGFloat = 0
    /// Bottom-edge bow in points (+ = sags down like a hanging drop, − = pulls up).
    /// Driven per frame by LiquidMotion for the jelly wobble; 0 at rest.
    var sag: CGFloat = 0

    var animatableData: AnimatablePair<
        AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, CGFloat>>,
        AnimatablePair<CGFloat, CGFloat>
    > {
        get { .init(.init(.init(width, height), .init(bottomRadius, shoulderRadius)), .init(chinWidth, chinHeight)) }
        set {
            width = newValue.first.first.first
            height = newValue.first.first.second
            bottomRadius = newValue.first.second.first
            shoulderRadius = newValue.first.second.second
            chinWidth = newValue.second.first
            chinHeight = newValue.second.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let s = min(shoulderRadius, height / 2)
        let r = min(bottomRadius, (width - 2 * s) / 2, height - s)
        let minX = rect.midX - width / 2 - s   // shoulder flares outward past the body
        let maxX = rect.midX + width / 2 + s
        let top = rect.minY
        let bottom = top + height

        var p = Path()
        p.move(to: CGPoint(x: minX, y: top))
        p.addQuadCurve(to: CGPoint(x: minX + s, y: top + s), control: CGPoint(x: minX + s, y: top))
        p.addLine(to: CGPoint(x: minX + s, y: bottom - r))
        p.addQuadCurve(to: CGPoint(x: minX + s + r, y: bottom), control: CGPoint(x: minX + s, y: bottom))

        // Chin (only if there's room on the straight bottom edge)
        let flat = (maxX - s - r) - (minX + s + r)
        if chinHeight > 0.5, chinWidth > 1, flat > chinWidth + 2 {
            let f = min(Tokens.Closed.chinFillet, chinHeight, (flat - chinWidth) / 2)
            let cr = min(Tokens.Closed.chinRadius, chinHeight / 2, chinWidth / 2)
            let l = rect.midX - chinWidth / 2, rr = rect.midX + chinWidth / 2
            let cb = bottom + chinHeight
            p.addLine(to: CGPoint(x: l - f, y: bottom))
            p.addQuadCurve(to: CGPoint(x: l, y: bottom + f), control: CGPoint(x: l, y: bottom))
            p.addLine(to: CGPoint(x: l, y: cb - cr))
            p.addQuadCurve(to: CGPoint(x: l + cr, y: cb), control: CGPoint(x: l, y: cb))
            p.addLine(to: CGPoint(x: rr - cr, y: cb))
            p.addQuadCurve(to: CGPoint(x: rr, y: cb - cr), control: CGPoint(x: rr, y: cb))
            p.addLine(to: CGPoint(x: rr, y: bottom + f))
            p.addQuadCurve(to: CGPoint(x: rr + f, y: bottom), control: CGPoint(x: rr, y: bottom))
        }

        if abs(sag) > 0.05 && chinHeight <= 0.5 {
            // Quadratic bow: control point at 2× sag puts the curve's midpoint exactly `sag` low.
            p.addQuadCurve(to: CGPoint(x: maxX - s - r, y: bottom),
                           control: CGPoint(x: rect.midX, y: bottom + 2 * sag))
        } else {
            p.addLine(to: CGPoint(x: maxX - s - r, y: bottom))
        }
        p.addQuadCurve(to: CGPoint(x: maxX - s, y: bottom - r), control: CGPoint(x: maxX - s, y: bottom))
        p.addLine(to: CGPoint(x: maxX - s, y: top + s))
        p.addQuadCurve(to: CGPoint(x: maxX, y: top), control: CGPoint(x: maxX - s, y: top))
        p.closeSubpath()
        return p
    }
}

extension NotchShape {
    static func closed(width: CGFloat, height: CGFloat, chin: Bool) -> NotchShape {
        NotchShape(width: width, height: height,
                   bottomRadius: Tokens.Closed.bottomRadius, shoulderRadius: Tokens.Closed.shoulder,
                   chinWidth: chin ? Tokens.Closed.chinWidth : 0,
                   chinHeight: chin ? Tokens.Closed.chinHeight : 0)
    }
    func sagging(_ amount: CGFloat) -> NotchShape {
        var copy = self
        copy.sag = amount
        return copy
    }

    static func open(height: CGFloat) -> NotchShape {
        NotchShape(width: Tokens.Size.openWidth, height: height,
                   bottomRadius: Tokens.Radius.openBottom, shoulderRadius: Tokens.Radius.shoulder,
                   chinWidth: Tokens.Closed.chinWidth, chinHeight: 0)
    }
}

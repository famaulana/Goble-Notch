import SwiftUI

/// Closed state. Left ear = source (album art, file, meeting dot); right ear = live status
/// (waveform, %, "in 8 min"). The middle is the hardware notch (or virtual pill).
/// The pet is drawn by NotchRootView on the menu bar left of the notch, not in here.
struct ClosedEarsView: View {
    let model: NotchViewModel
    let morph: Namespace.ID
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        let ear = env.currentEar
        let hasEars = ear.left != .none || ear.right != .none
        VStack(spacing: 0) {
            // Ear row: exactly the notch height, content vertically centred.
            HStack(spacing: 0) {
                if hasEars {
                    EarGlyphView(glyph: ear.left, morph: morph, side: .left)
                        .padding(.leading, Tokens.Closed.earOuterInset)
                        .padding(.trailing, Tokens.Closed.earInnerInset)
                        .frame(width: Tokens.Closed.earWidth, alignment: .leading)
                }
                Color.clear.frame(width: model.geometry.closedSize.width)   // hardware notch / pill
                if hasEars {
                    EarGlyphView(glyph: ear.right, morph: morph, side: .right)
                        .padding(.leading, Tokens.Closed.earInnerInset)
                        .padding(.trailing, Tokens.Closed.earOuterInset)
                        .frame(width: Tokens.Closed.earWidth, alignment: .trailing)
                }
            }
            .frame(height: model.geometry.closedSize.height)

        }
    }
}

struct EarGlyphView: View {
    enum Side { case left, right }
    let glyph: EarGlyph
    let morph: Namespace.ID
    let side: Side

    var body: some View {
        switch glyph {
        case .none:
            Color.clear
        case .image(let image):
            Image(nsImage: image)
                .resizable().aspectRatio(contentMode: .fill)
                .frame(width: Tokens.Closed.earGlyph, height: Tokens.Closed.earGlyph)
                .clipShape(RoundedRectangle(cornerRadius: Tokens.Closed.earGlyphRadius, style: .continuous))
                .matchedGeometryEffect(id: side == .left ? "ear.left.image" : "ear.right.image", in: morph)
        case .symbol(let name):
            Image(systemName: name).font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Tokens.Color.text)
        case .dot(let color):
            Circle().fill(color).frame(width: 8, height: 8)
        case .waveform(let playing):
            WaveformGlyph(playing: playing)
        case .progress(let value):
            HStack(spacing: Tokens.Spacing.xs) {
                StatusRing(progress: value, size: 12)
                Text("\(Int(value * 100))%").font(Tokens.Closed.earFont)
                    .foregroundStyle(Tokens.Color.text)
            }
        case .text(let text):
            Text(text).font(Tokens.Closed.earFont)
                .foregroundStyle(Tokens.Color.text).lineLimit(1).minimumScaleFactor(0.8)
        }
    }
}

/// Four bars. Animates with a TimelineView that pauses when not playing (0 CPU when paused).
struct WaveformGlyph: View {
    let playing: Bool
    var body: some View {
        // 8 fps is plenty for 4 tiny bars; stands still in Low Power Mode / when away.
        let animate = playing && !EnergyMonitor.shared.saving
        TimelineView(.animation(minimumInterval: 1 / 8, paused: !animate)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: 2) {
                ForEach(0..<4, id: \.self) { i in
                    // Typed steps: one long inline expression times out the x86_64 type-checker.
                    let k = Double(i)
                    let phase: Double = sin(t * (5 + k * 1.7) + k)
                    let height: CGFloat = playing ? 5 + 7 * CGFloat((phase + 1) / 2) : 3
                    Capsule().fill(Tokens.Color.text)
                        .frame(width: 2.5, height: height)
                }
            }
            .frame(height: 14)
        }
    }
}

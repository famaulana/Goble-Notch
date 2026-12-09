import AppKit
import SwiftUI

/// Plain white glyph control with a faint hover circle (no borders, no boxes).
struct GlyphButton: View {
    let systemName: String
    var size: CGFloat = 32
    var glyphSize: CGFloat = 15
    var label: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: glyphSize, weight: .semibold))
                .foregroundStyle(Tokens.Color.text)
                .frame(width: size, height: size)
                .background(Circle().fill(Tokens.Color.hoverCircle).opacity(hovering ? 1 : 0))
                // Hit area never smaller than 28 pt, even when the circle is drawn smaller.
                .frame(width: max(size, Tokens.Open.minHit), height: max(size, Tokens.Open.minHit))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .onHover { hovering = $0 }
        .animation(.notchQuick, value: hovering)
        .help(label)                      // every icon button explains itself on hover
        .accessibilityLabel(label)
    }
}

/// Springy press feedback shared by every tappable thing.
struct PressScaleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(.notchQuick, value: configuration.isPressed)
    }
}

/// Page dots at the bottom center.
struct PageDots: View {
    let groups: [PageGroup]
    let current: PageGroup
    var select: (PageGroup) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(groups) { group in
                Button { select(group) } label: {
                    Capsule()
                        .fill(group == current ? Tokens.Color.text : Tokens.Color.textTertiary)
                        .frame(width: group == current ? 14 : 5, height: 5)
                        .frame(height: 12)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(group.title)
                .accessibilityLabel(group.title)
            }
        }
        .animation(.page, value: current)
    }
}

/// Progress ring (green accent). Used in the header status and the compression ear.
struct StatusRing: View {
    var progress: Double
    var size: CGFloat = 14
    var lineWidth: CGFloat = 2
    var color: Color = Tokens.Color.accentGreen

    var body: some View {
        ZStack {
            Circle().stroke(Tokens.Color.textTertiary.opacity(0.5), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0.001, min(progress, 1)))
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: size, height: size)
        .animation(.notchQuick, value: progress)
    }
}

/// The top row of a page or card: label (+ detail) on the left, actions on the right.
/// Fixed height so every page's content starts at the same line.
struct SectionBar<Trailing: View>: View {
    let title: String
    var detail: String? = nil
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: Tokens.Spacing.s) {
            SectionLabel(text: title, trailing: detail)
            Spacer(minLength: Tokens.Spacing.s)
            HStack(spacing: Tokens.Spacing.xs) { trailing }
        }
        .frame(height: Tokens.Open.sectionBarHeight)
    }
}

extension SectionBar where Trailing == EmptyView {
    init(title: String, detail: String? = nil) {
        self.init(title: title, detail: detail) { EmptyView() }
    }
}

/// Section label like "THIS WEEK" or "SHELF".
struct SectionLabel: View {
    let text: String
    var trailing: String? = nil
    var body: some View {
        HStack(spacing: 6) {
            Text(text.uppercased()).font(Tokens.Typography.sectionLabel).tracking(0.6)
                .foregroundStyle(Tokens.Color.textSecondary)
            if let trailing {
                Text(trailing).font(Tokens.Typography.caption).foregroundStyle(Tokens.Color.textTertiary)
            }
        }
    }
}

/// Small gray chevrons at the body's sides for page navigation.
struct SideChevron: View {
    enum Side { case left, right }
    let side: Side
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: side == .left ? "chevron.left" : "chevron.right")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(hovering ? Tokens.Color.text : Tokens.Color.textTertiary)
                .frame(maxWidth: .infinity, minHeight: 44, maxHeight: 88)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(side == .left ? "Previous page" : "Next page")
    }
}

/// Empty states share one look: glyph + one line.
struct EmptyState: View {
    let symbol: String
    let text: String
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 22, weight: .medium))
            Text(text).font(Tokens.Typography.body)
        }
        .foregroundStyle(Tokens.Color.textSecondary)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

enum Haptics {
    /// Trackpad tick when the cursor enters a drop zone.
    @MainActor static func zoneEntered(enabled: Bool) {
        guard enabled else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }
    @MainActor static func actionCommitted(enabled: Bool) {
        guard enabled else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
    }
}

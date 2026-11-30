import SwiftUI

/// One lens-glass action bubble (92 pt). Shared by Shake-to-Act and the notch drop mode.
struct DropZoneBubble: View {
    let symbol: String
    let title: String
    var hovered: Bool

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 20, weight: .semibold))
            Text(title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.7), radius: 1.5, y: 1)
        .frame(width: Tokens.Size.lensBubble, height: Tokens.Size.lensBubble)
        .lensGlass(hovered: hovered)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
    }
}

/// Drag mode inside the notch: left = Keep (Shelf, AirDrop), center = Compress,
/// right = Convert / more. ⌥ and ⇧ hints along the bottom.
struct NotchDropModeView: View {
    let model: NotchViewModel
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        VStack(spacing: 10) {
            Spacer(minLength: model.geometry.closedSize.height)
            HStack(spacing: 36) {
                DropZoneBubble(symbol: "tray.and.arrow.down", title: "Keep", hovered: model.hoveredDropZone == .keep)
                DropZoneBubble(symbol: "arrow.down.right.and.arrow.up.left", title: "Compress",
                               hovered: model.hoveredDropZone == .compress)
                DropZoneBubble(symbol: "arrow.triangle.2.circlepath", title: "Convert",
                               hovered: model.hoveredDropZone == .convert)
            }
            ModifierHints()
            Spacer(minLength: 8)
        }
        .onChange(of: model.hoveredDropZone) { _, zone in
            if zone != nil { Haptics.zoneEntered(enabled: env.settings.hapticsEnabled) }
        }
    }
}

struct ModifierHints: View {
    var body: some View {
        HStack(spacing: 14) {
            hint("⌥", "Aggressive"); hint("⇧", "Keep original"); hint("Esc", "Cancel")
        }
        .font(Tokens.Typography.caption)
    }

    private func hint(_ key: String, _ text: String) -> some View {
        HStack(spacing: 4) {
            Text(key).foregroundStyle(Tokens.Color.text)
            Text(text).foregroundStyle(Tokens.Color.textSecondary)
        }
    }
}

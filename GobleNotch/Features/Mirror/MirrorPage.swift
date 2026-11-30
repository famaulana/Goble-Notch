import AVFoundation
import SwiftUI

struct MirrorPage: View {
    let service: MirrorService

    var body: some View {
        if service.permissionDenied {
            EmptyState(symbol: "video.slash", text: "Allow camera access in System Settings → Privacy")
        } else {
            HStack(spacing: Tokens.Spacing.xl) {
                CameraPreview(session: service.session, mirrored: service.mirrored, running: service.isRunning)
                    .frame(width: 320, height: 180)                       // 16:9
                    .clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.card + 2, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Tokens.Radius.card + 2, style: .continuous)
                        .strokeBorder(.white.opacity(0.08), lineWidth: 1))
                    .opacity(service.isRunning ? 1 : 0)
                    .animation(.easeOut(duration: 0.25), value: service.isRunning)

                VStack(alignment: .leading, spacing: Tokens.Spacing.m) {
                    SectionLabel(text: "Mic")
                    MicMeter(level: service.micLevel)
                    SectionLabel(text: "Camera")
                    Menu {
                        ForEach(service.cameras, id: \.uniqueID) { cam in
                            Button(cam.localizedName) { service.select(cameraID: cam.uniqueID) }
                        }
                    } label: {
                        Text(service.cameras.first { $0.uniqueID == service.selectedCameraID }?.localizedName ?? "Camera")
                            .font(Tokens.Typography.caption).lineLimit(1)
                    }
                    .menuStyle(.borderlessButton).fixedSize()
                    Toggle("Mirror", isOn: Binding(get: { service.mirrored }, set: { service.mirrored = $0 }))
                        .toggleStyle(.switch).controlSize(.mini).font(Tokens.Typography.caption)
                }
                .foregroundStyle(Tokens.Color.text)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// 12 segments; green → yellow near peak.
struct MicMeter: View {
    let level: Float
    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<12, id: \.self) { i in
                let on = Float(i) / 12 < level
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(on ? (i > 9 ? Color.yellow : Tokens.Color.accentGreen) : .white.opacity(0.12))
                    .frame(width: 6, height: 14)
            }
        }
        .animation(.linear(duration: 0.07), value: level)
        .accessibilityLabel("Mic level")
        .accessibilityValue("\(Int(level * 100)) percent")
    }
}

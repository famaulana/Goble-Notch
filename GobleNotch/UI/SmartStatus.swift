import SwiftUI

/// Header status slot (left of the date). Shows the single most useful live thing:
///   1. a running job → green ring + %
///   2. a focus timer → ring draining + time left
///   3. next meeting within 60 min → ring filling as it gets close + "in 22m"
///   4. otherwise a quiet timer glyph: click to start a focus session
/// Click opens a menu with focus presets. Ticks once a second only while the notch is open.
struct SmartStatus: View {
    @Environment(AppEnvironment.self) private var env
    @State private var hovering = false

    var body: some View {
        Menu {
            Section("Focus") {
                ForEach(FocusTimer.presets, id: \.self) { m in
                    Button("\(m) min") { env.focus.start(minutes: m) }
                }
            }
            if env.focus.isRunning {
                Button("+5 min") { env.focus.addMinutes(5) }
                Button("Stop focus", role: .destructive) { env.focus.stop() }
            }
        } label: {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                content(at: ctx.date)
            }
            .padding(.horizontal, 6).frame(height: 22)
            .background(Capsule().fill(Tokens.Color.hoverCircle).opacity(hovering ? 1 : 0))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { hovering = $0 }
        .animation(.notchQuick, value: hovering)
        .accessibilityLabel("Status and focus timer")
    }

    @ViewBuilder
    private func content(at date: Date) -> some View {
        if let p = env.compression.overallProgress {
            item(ring: p, color: Tokens.Color.accentGreen, text: "\(Int(p * 100))%")
        } else if env.focus.isRunning {
            item(ring: 1 - env.focus.progress(at: date), color: Tokens.Color.accentBlue,
                 text: FocusTimer.format(env.focus.remaining(at: date)))
        } else if let mins = meetingMinutes(at: date) {
            item(ring: 1 - mins / 60, color: Tokens.Color.meetingDot, text: "in \(Int(ceil(mins)))m")
        } else {
            Image(systemName: "timer").font(.system(size: 11, weight: .semibold))
                .foregroundStyle(hovering ? Tokens.Color.text : Tokens.Color.textTertiary)
        }
    }

    /// Minutes until the next meeting, only when it's within the hour.
    private func meetingMinutes(at date: Date) -> Double? {
        guard let next = env.calendar.nextEvent else { return nil }
        let m = next.start.timeIntervalSince(date) / 60
        return m > 0 && m <= 60 ? m : nil
    }

    private func item(ring: Double, color: Color, text: String) -> some View {
        HStack(spacing: 5) {
            StatusRing(progress: ring, size: 12, color: color)
            Text(text).font(Tokens.Typography.timecode).foregroundStyle(Tokens.Color.text)
        }
    }
}

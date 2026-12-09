import SwiftUI

/// Header status slot (left of the date). Shows the single most useful live thing:
///   1. a running job → green ring + %
///   2. a focus timer → ring draining + time left
///   3. next meeting within 60 min → ring filling as it gets close + "in 22m"
///   4. otherwise a quiet timer glyph: click to start a focus session
/// Click opens a menu with focus presets. Ticks once a second only while the notch is open
/// AND a time-dependent item is (or is about to be) shown; otherwise it renders once.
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
            TimelineView(schedule) { ctx in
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

    /// Per-second ticks only for the focus timer and the final hour before a meeting.
    /// Job progress is observed (no clock needed); the idle glyph is static.
    private var schedule: StatusSchedule {
        if env.compression.overallProgress != nil { return StatusSchedule() }
        if env.focus.isRunning { return StatusSchedule(tickFrom: .now, tickUntil: .distantFuture) }
        if let next = env.calendar.nextEvent, next.start > .now {
            return StatusSchedule(tickFrom: next.start.addingTimeInterval(-3600), tickUntil: next.start.addingTimeInterval(1))
        }
        return StatusSchedule()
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

/// One entry now; then, if set, one per second from `tickFrom` until `tickUntil`.
/// (Replaces an always-on `.periodic(by: 1)` that redrew a static glyph every second.)
struct StatusSchedule: TimelineSchedule {
    var tickFrom: Date?
    var tickUntil: Date?

    func entries(from start: Date, mode: TimelineScheduleMode) -> UnfoldFirstSequence<Date> {
        sequence(first: start) { d in
            guard let from = tickFrom, let until = tickUntil else { return nil }
            let next = d < from ? from : d.addingTimeInterval(1)
            return next <= until ? next : nil
        }
    }
}

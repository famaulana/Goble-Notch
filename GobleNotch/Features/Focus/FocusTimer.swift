import AppKit
import Observation

/// Focus timer that lives in the header's status ring (replaces the battery idea:
/// macOS already shows battery). One `Task.sleep` until the end, no ticking timer.
/// The ear's countdown text updates once a minute, then every second in the last minute.
@Observable
@MainActor
final class FocusTimer: NotchFeature {
    private(set) var endDate: Date?
    private(set) var startDate: Date?
    /// Drives the closed-ear text; refreshed at a slow cadence only while running.
    private(set) var earText = ""

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored weak var env: AppEnvironment?

    static let presets = [5, 15, 25, 50]

    var page: PageID? { nil }
    var isRunning: Bool { endDate != nil }

    var ear: EarState? {
        guard isRunning else { return nil }
        return EarState(priority: .timer, left: .symbol("timer"), right: .text(earText))
    }

    /// 0…1 elapsed, for the ring.
    func progress(at date: Date = .now) -> Double {
        guard let s = startDate, let e = endDate else { return 0 }
        return min(1, max(0, date.timeIntervalSince(s) / e.timeIntervalSince(s)))
    }

    func remaining(at date: Date = .now) -> TimeInterval {
        max(0, (endDate ?? date).timeIntervalSince(date))
    }

    func start(minutes: Int) {
        env?.settings.lastFocusMinutes = minutes
        startDate = .now
        endDate = .now.addingTimeInterval(TimeInterval(minutes * 60))
        run()
    }

    func addMinutes(_ m: Int) {
        guard let e = endDate else { return start(minutes: m) }
        endDate = e.addingTimeInterval(TimeInterval(m * 60))
        run()
    }

    func stop() {
        task?.cancel()
        withNotchAnimation(.notchQuick) { endDate = nil; startDate = nil }
    }

    private func run() {
        task?.cancel()
        task = Task { [weak self] in
            while let self, !Task.isCancelled {
                let left = self.remaining()
                if left <= 0 { self.finish(); return }
                self.earText = Self.format(left)
                // Sleep to the next visible change: next whole minute, or 1 s in the last minute.
                let step = left > 60 ? left.truncatingRemainder(dividingBy: 60) + 0.01 : 1
                try? await Task.sleep(for: .seconds(max(step, 0.2)))
            }
        }
    }

    private func finish() {
        stop()
        NSSound(named: "Glass")?.play()
        Haptics.actionCommitted(enabled: env?.settings.hapticsEnabled ?? true)
        env?.showToast("Focus done · take a break")
    }

    nonisolated static func format(_ t: TimeInterval) -> String {   // pure, callable anywhere
        t > 60 ? "\(Int(ceil(t / 60)))m" : "\(Int(ceil(t)))s"
    }
}

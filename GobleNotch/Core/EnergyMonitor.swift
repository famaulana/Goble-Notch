import AppKit
import Darwin
import Observation

/// Battery guard. Battery drain is the #1 reason people uninstall notch apps, so every
/// animation and background check in Goble Notch asks this first.
///   • `away`: displays asleep or the session is locked/switched out → background work pauses.
///   • `lowPower`: macOS Low Power Mode → decorative motion (pets, waveform, liquid pulse) stops.
@Observable
@MainActor
final class EnergyMonitor {
    static let shared = EnergyMonitor()

    private(set) var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    private(set) var away = false
    /// True when decorative animation should stand still.
    var saving: Bool { lowPower || away }

    /// Called with `away` whenever it changes (AppEnvironment pauses/resumes work).
    @ObservationIgnored var onAwayChange: ((Bool) -> Void)?
    @ObservationIgnored private var tokens: [NSObjectProtocol] = []

    private init() {
        let ws = NSWorkspace.shared.notificationCenter
        let dn = DistributedNotificationCenter.default()
        func watch(_ center: NotificationCenter, _ name: Notification.Name, _ body: @escaping @MainActor () -> Void) {
            tokens.append(center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { body() }
            })
        }
        watch(.default, .NSProcessInfoPowerStateDidChange) { [weak self] in
            self?.lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        watch(ws, NSWorkspace.screensDidSleepNotification) { [weak self] in self?.setAway(true) }
        watch(ws, NSWorkspace.screensDidWakeNotification) { [weak self] in self?.setAway(false) }
        watch(ws, NSWorkspace.sessionDidResignActiveNotification) { [weak self] in self?.setAway(true) }
        watch(ws, NSWorkspace.sessionDidBecomeActiveNotification) { [weak self] in self?.setAway(false) }
        watch(dn, .init("com.apple.screenIsLocked")) { [weak self] in self?.setAway(true) }
        watch(dn, .init("com.apple.screenIsUnlocked")) { [weak self] in self?.setAway(false) }
    }

    private func setAway(_ value: Bool) {
        guard value != away else { return }
        away = value
        Log.perf.info("Energy: away=\(value, privacy: .public) lowPower=\(self.lowPower, privacy: .public)")
        onAwayChange?(value)
    }

    // MARK: Self-measurement (Settings → General shows it, so users can check us)

    @ObservationIgnored private var lastCPU: (cpu: Double, wall: TimeInterval)?

    /// Goble Notch's own CPU use since the previous call, in percent of one core.
    func cpuPercent() -> Double {
        var u = rusage()
        getrusage(RUSAGE_SELF, &u)
        let cpu = Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec)
            + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1_000_000
        let wall = ProcessInfo.processInfo.systemUptime
        defer { lastCPU = (cpu, wall) }
        guard let last = lastCPU, wall > last.wall else { return 0 }
        return max(0, (cpu - last.cpu) / (wall - last.wall) * 100)
    }

    /// Memory as Activity Monitor shows it (physical footprint), in bytes.
    static func memoryFootprint() -> Int64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return kr == KERN_SUCCESS ? Int64(info.phys_footprint) : 0
    }
}

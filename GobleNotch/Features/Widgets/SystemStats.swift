import Darwin
import Foundation
import Observation

/// CPU %, memory used, network ↓/↑ — sampled once a second ONLY while the Widgets page
/// is visible (start/stop from the page lifecycle). Uses Mach host statistics and
/// getifaddrs: no permissions, no helper.
@Observable
@MainActor
final class SystemStats {
    private(set) var cpu: Double = 0                  // 0…1
    private(set) var cpuHistory: [Double] = []        // last 30 s
    private(set) var memoryUsed: Double = 0           // bytes
    let memoryTotal = Double(ProcessInfo.processInfo.physicalMemory)
    private(set) var downPerSec: Double = 0
    private(set) var upPerSec: Double = 0

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var lastTicks: (busy: UInt64, total: UInt64)?
    @ObservationIgnored private var lastNet: (rx: UInt64, tx: UInt64, at: Date)?

    func start() {
        guard task == nil else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                self?.sample()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        lastTicks = nil
        lastNet = nil
    }

    private func sample() {
        // CPU
        if let t = Self.cpuTicks() {
            if let l = lastTicks, t.total > l.total {
                cpu = Double(t.busy - l.busy) / Double(t.total - l.total)
                cpuHistory.append(cpu)
                if cpuHistory.count > 30 { cpuHistory.removeFirst(cpuHistory.count - 30) }
            }
            lastTicks = t
        }
        // Memory
        if let used = Self.memoryUsedBytes() { memoryUsed = used }
        // Network
        let n = Self.networkBytes()
        if let l = lastNet {
            let dt = max(0.2, Date.now.timeIntervalSince(l.at))
            downPerSec = Double(n.rx &- l.rx) / dt
            upPerSec = Double(n.tx &- l.tx) / dt
        }
        lastNet = (n.rx, n.tx, .now)
    }

    nonisolated private static func cpuTicks() -> (busy: UInt64, total: UInt64)? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
        let r = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard r == KERN_SUCCESS else { return nil }
        let user = UInt64(info.cpu_ticks.0), sys = UInt64(info.cpu_ticks.1)
        let idle = UInt64(info.cpu_ticks.2), nice = UInt64(info.cpu_ticks.3)
        return (user + sys + nice, user + sys + nice + idle)
    }

    nonisolated private static func memoryUsedBytes() -> Double? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let r = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard r == KERN_SUCCESS else { return nil }
        let page = Double(vm_kernel_page_size)
        // Same idea as Activity Monitor's "Memory Used": app + wired + compressed.
        let used = Double(stats.internal_page_count) - Double(stats.purgeable_count)
            + Double(stats.wire_count) + Double(stats.compressor_page_count)
        return used * page
    }

    nonisolated private static func networkBytes() -> (rx: UInt64, tx: UInt64) {
        var rx: UInt64 = 0, tx: UInt64 = 0
        var ifap: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifap) == 0, let first = ifap else { return (0, 0) }
        defer { freeifaddrs(ifap) }
        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let ifa = ptr.pointee
            guard let addr = ifa.ifa_addr, addr.pointee.sa_family == UInt8(AF_LINK),
                  let data = ifa.ifa_data?.assumingMemoryBound(to: if_data.self) else { continue }
            let name = String(cString: ifa.ifa_name)
            guard name.hasPrefix("en") || name.hasPrefix("pdp_ip") else { continue }   // Wi-Fi/Ethernet/tethering
            rx += UInt64(data.pointee.ifi_ibytes)
            tx += UInt64(data.pointee.ifi_obytes)
        }
        return (rx, tx)
    }
}

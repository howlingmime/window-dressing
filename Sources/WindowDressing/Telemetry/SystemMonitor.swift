import Foundation
import Darwin
import Combine

/// Samples whole-machine CPU, memory, and network throughput.
@MainActor
final class SystemMonitor: ObservableObject {
    struct Snapshot: Sendable {
        var cpuPercent: Double      // 0–100 (sum of all cores normalized)
        var memoryUsedFraction: Double // 0–1
        var memoryUsedBytes: UInt64
        var memoryTotalBytes: UInt64
        var netInBytesPerSec: Double
        var netOutBytesPerSec: Double
    }

    @Published private(set) var snapshot = Snapshot(cpuPercent: 0,
                                                    memoryUsedFraction: 0,
                                                    memoryUsedBytes: 0,
                                                    memoryTotalBytes: 0,
                                                    netInBytesPerSec: 0,
                                                    netOutBytesPerSec: 0)

    private var timer: Timer?
    private var previousCPUTicks: (user: UInt64, sys: UInt64, idle: UInt64, nice: UInt64)?
    private var previousNet: (inB: UInt64, outB: UInt64, t: TimeInterval)?

    func start() {
        guard timer == nil else { return }
        sample() // immediate
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.sample() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func sample() {
        var newSnap = snapshot
        if let cpu = readCPU() { newSnap.cpuPercent = cpu }
        if let mem = readMemory() {
            newSnap.memoryUsedBytes = mem.used
            newSnap.memoryTotalBytes = mem.total
            newSnap.memoryUsedFraction = mem.total > 0 ? Double(mem.used) / Double(mem.total) : 0
        }
        if let net = readNet() {
            newSnap.netInBytesPerSec = net.inRate
            newSnap.netOutBytesPerSec = net.outRate
        }
        snapshot = newSnap
    }

    // MARK: - CPU

    private func readCPU() -> Double? {
        var cpuLoad = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
        let result: kern_return_t = withUnsafeMutablePointer(to: &cpuLoad) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { reb in
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, reb, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }

        let user = UInt64(cpuLoad.cpu_ticks.0)
        let sys  = UInt64(cpuLoad.cpu_ticks.1)
        let idle = UInt64(cpuLoad.cpu_ticks.2)
        let nice = UInt64(cpuLoad.cpu_ticks.3)

        defer { previousCPUTicks = (user, sys, idle, nice) }
        guard let prev = previousCPUTicks else { return 0 }

        let dUser = user &- prev.user
        let dSys  = sys  &- prev.sys
        let dIdle = idle &- prev.idle
        let dNice = nice &- prev.nice
        let total = dUser &+ dSys &+ dIdle &+ dNice
        guard total > 0 else { return 0 }
        let busy = dUser &+ dSys &+ dNice
        return min(100, Double(busy) / Double(total) * 100.0)
    }

    // MARK: - Memory

    private func readMemory() -> (used: UInt64, total: UInt64)? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let r: kern_return_t = withUnsafeMutablePointer(to: &stats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { reb in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, reb, &count)
            }
        }
        guard r == KERN_SUCCESS else { return nil }

        var pageSize: vm_size_t = 0
        host_page_size(mach_host_self(), &pageSize)
        let page = UInt64(pageSize)

        // "Used" by Activity Monitor's definition is roughly: active + wired + compressed.
        // Inactive and speculative are reclaimable.
        let active     = UInt64(stats.active_count)     * page
        let wired      = UInt64(stats.wire_count)       * page
        let compressed = UInt64(stats.compressor_page_count) * page
        let inactive   = UInt64(stats.inactive_count)   * page
        let free       = UInt64(stats.free_count)       * page
        let speculative = UInt64(stats.speculative_count) * page

        let used = active &+ wired &+ compressed
        let total = used &+ inactive &+ free &+ speculative
        return (used, total)
    }

    // MARK: - Network

    private func readNet() -> (inRate: Double, outRate: Double)? {
        var inB: UInt64 = 0
        var outB: UInt64 = 0
        var ifap: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifap) == 0, let first = ifap else { return nil }
        defer { freeifaddrs(ifap) }
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = ptr {
            defer { ptr = cur.pointee.ifa_next }
            // Only count link-layer rows (the per-interface counters live there)
            guard let sa = cur.pointee.ifa_addr else { continue }
            if sa.pointee.sa_family != UInt8(AF_LINK) { continue }
            // Skip loopback to avoid double-counting localhost noise
            let name = String(cString: cur.pointee.ifa_name)
            if name.hasPrefix("lo") { continue }
            if let data = cur.pointee.ifa_data {
                let d = data.assumingMemoryBound(to: if_data.self).pointee
                inB  &+= UInt64(d.ifi_ibytes)
                outB &+= UInt64(d.ifi_obytes)
            }
        }
        let now = Date().timeIntervalSince1970
        defer { previousNet = (inB, outB, now) }
        guard let prev = previousNet else { return (0, 0) }
        let dt = max(0.0001, now - prev.t)
        let inRate  = Double(inB  &- prev.inB)  / dt
        let outRate = Double(outB &- prev.outB) / dt
        return (inRate, outRate)
    }
}

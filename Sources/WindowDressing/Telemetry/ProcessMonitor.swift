import Foundation
import Darwin
import AppKit

/// Tracks per-PID CPU usage by sampling `proc_pidinfo(PROC_PIDTASKINFO)`
/// every second. Returned `cpuPercent` is the Activity Monitor convention:
/// 100% per fully-pinned core, so a single thread maxed = 100, all 8 cores
/// maxed = 800, etc.
@MainActor
final class ProcessMonitor: ObservableObject {
    struct ProcStat: Sendable {
        var pid: pid_t
        var name: String
        var cpuPercent: Double
        var residentBytes: UInt64
        var threads: Int
        var lastSampledAt: Date
    }

    private struct Sample {
        var totalCPUNs: UInt64
        var t: TimeInterval
    }

    private var samples: [pid_t: Sample] = [:]
    /// Latest computed stats per PID, available to overlay views.
    @Published private(set) var stats: [pid_t: ProcStat] = [:]

    private var timer: Timer?

    func start() {
        guard timer == nil else { return }
        tick()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func stat(for pid: pid_t) -> ProcStat? { stats[pid] }

    /// Force-refresh and return immediately, for the inspector popover.
    func sampleNow(pid: pid_t) -> ProcStat? {
        if let ti = taskInfo(for: pid) {
            // For a one-shot we don't have a delta; return last known if we have it
            let now = Date().timeIntervalSince1970
            let totalNs = ti.pti_total_user &+ ti.pti_total_system
            if let prev = samples[pid] {
                let dt = max(0.0001, now - prev.t)
                let pct = Double(totalNs &- prev.totalCPUNs) / 1e9 / dt * 100.0
                samples[pid] = Sample(totalCPUNs: totalNs, t: now)
                let name = (NSRunningApplication(processIdentifier: pid)?.localizedName) ?? processName(pid: pid)
                let s = ProcStat(pid: pid,
                                 name: name ?? "pid \(pid)",
                                 cpuPercent: max(0, pct),
                                 residentBytes: UInt64(ti.pti_resident_size),
                                 threads: Int(ti.pti_threadnum),
                                 lastSampledAt: Date())
                stats[pid] = s
                return s
            } else {
                samples[pid] = Sample(totalCPUNs: totalNs, t: now)
            }
        }
        return stats[pid]
    }

    private func tick() {
        let now = Date().timeIntervalSince1970
        var fresh: [pid_t: ProcStat] = [:]
        // Iterate over GUI apps. Non-GUI processes don't have windows, so we
        // don't need them for the overlay; the inspector samples on demand.
        for app in NSWorkspace.shared.runningApplications {
            let pid = app.processIdentifier
            guard pid > 0 else { continue }
            guard let ti = taskInfo(for: pid) else { continue }
            let totalNs = ti.pti_total_user &+ ti.pti_total_system
            let prev = samples[pid]
            samples[pid] = Sample(totalCPUNs: totalNs, t: now)
            let pct: Double
            if let prev {
                let dt = max(0.0001, now - prev.t)
                pct = max(0, Double(totalNs &- prev.totalCPUNs) / 1e9 / dt * 100.0)
            } else {
                pct = 0
            }
            fresh[pid] = ProcStat(pid: pid,
                                  name: app.localizedName ?? processName(pid: pid) ?? "pid \(pid)",
                                  cpuPercent: pct,
                                  residentBytes: UInt64(ti.pti_resident_size),
                                  threads: Int(ti.pti_threadnum),
                                  lastSampledAt: Date())
        }
        stats = fresh
        // Trim sample dict to PIDs we still care about
        let alive = Set(fresh.keys)
        samples = samples.filter { alive.contains($0.key) }
    }

    private func taskInfo(for pid: pid_t) -> proc_taskinfo? {
        var ti = proc_taskinfo()
        let size = MemoryLayout<proc_taskinfo>.size
        let r = withUnsafeMutablePointer(to: &ti) { ptr -> Int32 in
            proc_pidinfo(pid, PROC_PIDTASKINFO, 0, ptr, Int32(size))
        }
        return r == Int32(size) ? ti : nil
    }

    private func processName(pid: pid_t) -> String? {
        var buf = [UInt8](repeating: 0, count: 4096)
        let n = buf.withUnsafeMutableBytes { raw -> Int32 in
            proc_name(pid, raw.baseAddress, UInt32(raw.count))
        }
        guard n > 0 else { return nil }
        // Truncate at first NUL
        let endIdx = buf.firstIndex(of: 0) ?? buf.count
        return String(decoding: buf[0..<endIdx], as: UTF8.self)
    }
}

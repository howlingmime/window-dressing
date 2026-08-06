import Foundation
import Darwin
import AppKit

/// Tracks per-PID CPU usage by sampling `proc_pidinfo(PROC_PIDTASKINFO)`
/// every second. `cpuPercent` follows Activity Monitor convention:
/// 100% per fully-pinned core (4 pinned cores = 400%).
@MainActor
final class ProcessMonitor: ObservableObject {
    struct ProcStat: Sendable {
        var pid: pid_t
        var name: String
        var cpuPercent: Double
        var residentBytes: UInt64
        var threads: Int
        /// Bytes read/written (cumulative). Use deltas across samples for rate.
        var bytesIn: UInt64
        var bytesOut: UInt64
        /// Disk I/O rate (bytes/sec) — derived from successive samples.
        var diskBytesPerSec: Double
        /// Rough energy impact heuristic: weighted CPU + I/O. Activity Monitor's
        /// actual algorithm is private; this matches its directional behavior.
        var energyImpact: Double
        var lastSampledAt: Date
    }

    /// PIDs the rest of the app currently cares about. When nil we sample all
    /// running GUI apps; when set, we only sample PIDs in this set plus our own.
    var interestingPIDs: Set<pid_t>?

    private struct Sample {
        var totalCPUNs: UInt64
        var t: TimeInterval
        var bytesIn: UInt64
        var bytesOut: UInt64
    }

    private var samples: [pid_t: Sample] = [:]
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

    /// Sample a single PID synchronously — for the inspector popover.
    func sampleNow(pid: pid_t) -> ProcStat? {
        let now = Date().timeIntervalSince1970
        guard let ti = taskInfo(for: pid) else { return stats[pid] }
        let rusage = procRusage(for: pid)
        let totalNs = ti.pti_total_user &+ ti.pti_total_system
        let bytesIn  = rusage?.ri_diskio_bytesread ?? 0
        let bytesOut = rusage?.ri_diskio_byteswritten ?? 0
        let prev = samples[pid]
        samples[pid] = Sample(totalCPUNs: totalNs, t: now, bytesIn: bytesIn, bytesOut: bytesOut)
        let cpuPct: Double
        let dRate: Double
        if let prev {
            let dt = max(0.0001, now - prev.t)
            cpuPct = max(0, Double(totalNs &- prev.totalCPUNs) / 1e9 / dt * 100.0)
            dRate = Double((bytesIn &+ bytesOut) &- (prev.bytesIn &+ prev.bytesOut)) / dt
        } else {
            cpuPct = 0
            dRate = 0
        }
        let name = NSRunningApplication(processIdentifier: pid)?.localizedName
            ?? processName(pid: pid)
            ?? "pid \(pid)"
        let energy = cpuPct * 0.6 + min(dRate / 1_000_000, 100) * 4
        let s = ProcStat(pid: pid, name: name,
                         cpuPercent: cpuPct,
                         residentBytes: UInt64(ti.pti_resident_size),
                         threads: Int(ti.pti_threadnum),
                         bytesIn: bytesIn, bytesOut: bytesOut,
                         diskBytesPerSec: max(0, dRate),
                         energyImpact: energy,
                         lastSampledAt: Date())
        stats[pid] = s
        return s
    }

    /// Enumerate child PIDs of a given parent (used by the inspector's top-N
    /// children list). Returns sampled stats for the children we can see.
    func childrenStats(of parent: pid_t, limit: Int = 5) -> [ProcStat] {
        let allPIDs = allRunningPIDs()
        var children: [pid_t] = []
        for pid in allPIDs {
            if parentPID(of: pid) == parent { children.append(pid) }
        }
        var out: [ProcStat] = []
        for pid in children {
            if let s = sampleNow(pid: pid) { out.append(s) }
        }
        out.sort { $0.cpuPercent > $1.cpuPercent }
        return Array(out.prefix(limit))
    }

    private func tick() {
        let now = Date().timeIntervalSince1970
        var fresh: [pid_t: ProcStat] = [:]
        // If we have a restricted interesting-PID set, prefer it; otherwise
        // walk all GUI apps as before.
        let pidsToSample: [pid_t]
        if let set = interestingPIDs, !set.isEmpty {
            pidsToSample = Array(set)
        } else {
            pidsToSample = NSWorkspace.shared.runningApplications
                .map { $0.processIdentifier }
                .filter { $0 > 0 }
        }
        for pid in pidsToSample {
            guard let ti = taskInfo(for: pid) else { continue }
            let rusage = procRusage(for: pid)
            let bytesIn  = rusage?.ri_diskio_bytesread    ?? 0
            let bytesOut = rusage?.ri_diskio_byteswritten ?? 0
            let totalNs = ti.pti_total_user &+ ti.pti_total_system
            let prev = samples[pid]
            samples[pid] = Sample(totalCPUNs: totalNs, t: now, bytesIn: bytesIn, bytesOut: bytesOut)
            let cpuPct: Double
            let dRate: Double
            if let prev {
                let dt = max(0.0001, now - prev.t)
                cpuPct = max(0, Double(totalNs &- prev.totalCPUNs) / 1e9 / dt * 100.0)
                dRate = Double((bytesIn &+ bytesOut) &- (prev.bytesIn &+ prev.bytesOut)) / dt
            } else {
                cpuPct = 0; dRate = 0
            }
            let name = NSRunningApplication(processIdentifier: pid)?.localizedName
                ?? processName(pid: pid) ?? "pid \(pid)"
            let energy = cpuPct * 0.6 + min(dRate / 1_000_000, 100) * 4
            fresh[pid] = ProcStat(pid: pid, name: name,
                                  cpuPercent: cpuPct,
                                  residentBytes: UInt64(ti.pti_resident_size),
                                  threads: Int(ti.pti_threadnum),
                                  bytesIn: bytesIn, bytesOut: bytesOut,
                                  diskBytesPerSec: max(0, dRate),
                                  energyImpact: energy,
                                  lastSampledAt: Date())
        }
        stats = fresh
        let alive = Set(fresh.keys)
        samples = samples.filter { alive.contains($0.key) }
    }

    // MARK: - Low-level helpers

    private func taskInfo(for pid: pid_t) -> proc_taskinfo? {
        var ti = proc_taskinfo()
        let size = MemoryLayout<proc_taskinfo>.size
        let r = withUnsafeMutablePointer(to: &ti) { ptr -> Int32 in
            proc_pidinfo(pid, PROC_PIDTASKINFO, 0, ptr, Int32(size))
        }
        return r == Int32(size) ? ti : nil
    }

    private func procRusage(for pid: pid_t) -> rusage_info_v6? {
        var info = rusage_info_v6()
        let r = withUnsafeMutablePointer(to: &info) { ptr -> Int32 in
            ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { reb in
                proc_pid_rusage(pid, RUSAGE_INFO_V6, reb)
            }
        }
        return r == 0 ? info : nil
    }

    private func processName(pid: pid_t) -> String? {
        var buf = [UInt8](repeating: 0, count: 4096)
        let n = buf.withUnsafeMutableBytes { raw -> Int32 in
            proc_name(pid, raw.baseAddress, UInt32(raw.count))
        }
        guard n > 0 else { return nil }
        let endIdx = buf.firstIndex(of: 0) ?? buf.count
        return String(decoding: buf[0..<endIdx], as: UTF8.self)
    }

    private func allRunningPIDs() -> [pid_t] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(count) * 2)
        let actual = pids.withUnsafeMutableBufferPointer { buf -> Int32 in
            proc_listallpids(buf.baseAddress, Int32(buf.count) * Int32(MemoryLayout<pid_t>.size))
        }
        let n = Int(actual) / MemoryLayout<pid_t>.size
        return Array(pids.prefix(n)).filter { $0 > 0 }
    }

    private func parentPID(of pid: pid_t) -> pid_t? {
        var info = proc_bsdinfo()
        let size = MemoryLayout<proc_bsdinfo>.size
        let r = withUnsafeMutablePointer(to: &info) { ptr -> Int32 in
            proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, ptr, Int32(size))
        }
        return r == Int32(size) ? pid_t(info.pbi_ppid) : nil
    }
}

import Foundation
import Combine

/// Watches `~/.claude/` for the current session's token usage and overall
/// daily activity. Pure file-system polling — no network, no API key.
@MainActor
final class ClaudeUsageMonitor: ObservableObject {
    struct Snapshot: Sendable {
        var sessionId: String?
        var sessionProject: String?         // e.g. "window-dressing"
        var sessionInput: UInt64 = 0
        var sessionCacheCreate: UInt64 = 0
        var sessionCacheRead: UInt64 = 0
        var sessionOutput: UInt64 = 0
        var sessionMessages: Int = 0
        var sessionToolCalls: Int = 0
        var sessionUpdatedAt: Date?
        var activeModel: String?            // e.g. "claude-opus-4-7"

        /// Rolling tokens/sec over the last 30 s window.
        var inputTokensPerSec: Double = 0
        var outputTokensPerSec: Double = 0

        /// Approximate session cost in USD using the pricing table below.
        var sessionCostUSD: Double = 0
        /// Approximate today's cost across *all* projects.
        var todayCostUSD: Double = 0

        var todayMessages: Int = 0
        var todaySessions: Int = 0
        var todayToolCalls: Int = 0

        var totalTokens: UInt64 {
            sessionInput &+ sessionCacheCreate &+ sessionCacheRead &+ sessionOutput
        }
    }

    @Published private(set) var snapshot = Snapshot()

    private var timer: Timer?
    private var dailyTimer: Timer?
    private var activeFile: URL?
    private var activeOffset: UInt64 = 0
    private var activeMTime: Date?
    /// Recent samples for rolling rate calculation: (t, totalInput, totalOutput)
    private var rateSamples: [(t: TimeInterval, inT: UInt64, outT: UInt64)] = []
    private let claudeRoot = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude")

    func start() {
        guard timer == nil else { return }
        tick()
        timer = Timer.scheduledTimer(withTimeInterval: 4.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        // Slower scan for "today across all projects" — every 5 minutes.
        dailyTotalsTick()
        dailyTimer = Timer.scheduledTimer(withTimeInterval: 300.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.dailyTotalsTick() }
        }
    }

    func stop() {
        timer?.invalidate(); timer = nil
        dailyTimer?.invalidate(); dailyTimer = nil
    }

    private func tick() {
        var snap = snapshot
        if let (url, project, mtime) = findActiveSession() {
            if activeFile != url {
                activeFile = url
                activeOffset = 0
                activeMTime = nil
                snap = Snapshot(sessionId: url.deletingPathExtension().lastPathComponent,
                                sessionProject: project,
                                sessionUpdatedAt: mtime,
                                todayCostUSD: snap.todayCostUSD,
                                todayMessages: snap.todayMessages,
                                todaySessions: snap.todaySessions,
                                todayToolCalls: snap.todayToolCalls)
                rateSamples.removeAll()
            }
            if activeMTime != mtime {
                activeMTime = mtime
                ingestNewLines(from: url, intoBase: &snap, project: project)
                snap.sessionUpdatedAt = mtime
            }
        }

        // Recompute derived values (cost, rate) every tick
        snap.sessionCostUSD = estimateCost(model: snap.activeModel,
                                           input: snap.sessionInput,
                                           cacheRead: snap.sessionCacheRead,
                                           cacheWrite: snap.sessionCacheCreate,
                                           output: snap.sessionOutput)
        // Append a rate sample and trim
        let now = Date().timeIntervalSince1970
        rateSamples.append((now, snap.sessionInput &+ snap.sessionCacheCreate &+ snap.sessionCacheRead, snap.sessionOutput))
        rateSamples.removeAll { now - $0.t > 30 }
        if let first = rateSamples.first, rateSamples.count > 1 {
            let dt = max(0.001, now - first.t)
            let last = rateSamples.last!
            snap.inputTokensPerSec  = Double(last.inT  &- first.inT)  / dt
            snap.outputTokensPerSec = Double(last.outT &- first.outT) / dt
        }

        // stats-cache.json daily totals
        if let s = readTodayStatsCache() {
            snap.todayMessages  = s.messages
            snap.todaySessions  = s.sessions
            snap.todayToolCalls = s.toolCalls
        }
        snapshot = snap
    }

    // MARK: - Active session discovery

    private func findActiveSession() -> (URL, String, Date)? {
        let projectsDir = claudeRoot.appendingPathComponent("projects")
        guard let projectDirs = try? FileManager.default.contentsOfDirectory(
            at: projectsDir,
            includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey],
            options: [.skipsHiddenFiles])
        else { return nil }

        var best: (URL, String, Date)?
        for proj in projectDirs {
            guard let files = try? FileManager.default.contentsOfDirectory(
                at: proj,
                includingPropertiesForKeys: [.contentModificationDateKey],
                options: [.skipsHiddenFiles])
            else { continue }
            for f in files where f.pathExtension == "jsonl" {
                let mtime = (try? f.resourceValues(forKeys: [.contentModificationDateKey]))?
                    .contentModificationDate ?? .distantPast
                if best == nil || mtime > best!.2 {
                    let projName = proj.lastPathComponent
                        .split(separator: "-").last.map(String.init) ?? proj.lastPathComponent
                    best = (f, projName, mtime)
                }
            }
        }
        return best
    }

    private func ingestNewLines(from url: URL, intoBase snap: inout Snapshot, project: String) {
        guard let h = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? h.close() }
        do {
            try h.seek(toOffset: activeOffset)
        } catch {
            activeOffset = 0
            try? h.seek(toOffset: 0)
            snap = Snapshot(sessionId: snap.sessionId,
                            sessionProject: project,
                            sessionUpdatedAt: snap.sessionUpdatedAt,
                            todayCostUSD: snap.todayCostUSD,
                            todayMessages: snap.todayMessages,
                            todaySessions: snap.todaySessions,
                            todayToolCalls: snap.todayToolCalls)
        }
        let data = (try? h.readToEnd()) ?? Data()
        if data.isEmpty { return }

        var consumed: UInt64 = 0
        var search = data.startIndex
        while let nl = data[search..<data.endIndex].firstIndex(of: 0x0A) {
            consume(lineData: data[search..<nl], into: &snap, project: project)
            consumed = UInt64(nl - data.startIndex + 1)
            search = data.index(after: nl)
        }
        activeOffset &+= consumed
    }

    private func consume(lineData: Data, into snap: inout Snapshot, project: String) {
        guard !lineData.isEmpty,
              let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any]
        else { return }

        let type = obj["type"] as? String
        if type == "user" {
            snap.sessionMessages += 1
            if let m = obj["message"] as? [String: Any],
               let arr = m["content"] as? [[String: Any]] {
                for c in arr where (c["type"] as? String) == "tool_result" {
                    snap.sessionToolCalls += 1
                }
            }
        } else if type == "assistant" {
            snap.sessionMessages += 1
            if let m = obj["message"] as? [String: Any] {
                if let model = m["model"] as? String { snap.activeModel = model }
                if let usage = m["usage"] as? [String: Any] {
                    snap.sessionInput      &+= asUInt(usage["input_tokens"])
                    snap.sessionOutput     &+= asUInt(usage["output_tokens"])
                    snap.sessionCacheCreate &+= asUInt(usage["cache_creation_input_tokens"])
                    snap.sessionCacheRead   &+= asUInt(usage["cache_read_input_tokens"])
                }
            }
        }
        snap.sessionProject = project
    }

    private func asUInt(_ any: Any?) -> UInt64 {
        if let n = any as? NSNumber { return n.uint64Value }
        if let s = any as? String, let v = UInt64(s) { return v }
        return 0
    }

    // MARK: - stats-cache.json

    private struct TodayStats { var messages = 0; var sessions = 0; var toolCalls = 0 }

    private func readTodayStatsCache() -> TodayStats? {
        let url = claudeRoot.appendingPathComponent("stats-cache.json")
        guard let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let arr = json["dailyActivity"] as? [[String: Any]]
        else { return nil }
        let today = todayDateString()
        for entry in arr.reversed() {
            if let d = entry["date"] as? String, d == today {
                var s = TodayStats()
                s.messages  = (entry["messageCount"]  as? Int) ?? 0
                s.sessions  = (entry["sessionCount"]  as? Int) ?? 0
                s.toolCalls = (entry["toolCallCount"] as? Int) ?? 0
                return s
            }
        }
        return TodayStats()
    }

    // MARK: - Aggregate today's cost across all projects

    private func dailyTotalsTick() {
        // Walk every project dir, look at jsonl files modified today; sum cost.
        // This is the expensive path — runs every 5 minutes only.
        let projectsDir = claudeRoot.appendingPathComponent("projects")
        guard let projectDirs = try? FileManager.default.contentsOfDirectory(
            at: projectsDir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles])
        else { return }
        let startOfToday = Calendar.current.startOfDay(for: Date())
        var totalCost: Double = 0
        for proj in projectDirs {
            guard let files = try? FileManager.default.contentsOfDirectory(
                at: proj,
                includingPropertiesForKeys: [.contentModificationDateKey],
                options: [.skipsHiddenFiles])
            else { continue }
            for f in files where f.pathExtension == "jsonl" {
                let mtime = (try? f.resourceValues(forKeys: [.contentModificationDateKey]))?
                    .contentModificationDate ?? .distantPast
                if mtime < startOfToday { continue }
                totalCost += scanFileCost(url: f, since: startOfToday)
            }
        }
        snapshot.todayCostUSD = totalCost
    }

    private func scanFileCost(url: URL, since: Date) -> Double {
        guard let data = try? Data(contentsOf: url) else { return 0 }
        var model: String?
        var input: UInt64 = 0, cacheR: UInt64 = 0, cacheW: UInt64 = 0, output: UInt64 = 0
        // Just sum everything in the file; the assumption that files modified
        // today are mostly today's work is good enough for an at-a-glance figure.
        var i = data.startIndex
        while let nl = data[i..<data.endIndex].firstIndex(of: 0x0A) {
            defer { i = data.index(after: nl) }
            let line = data[i..<nl]
            guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  (obj["type"] as? String) == "assistant",
                  let m = obj["message"] as? [String: Any] else { continue }
            if let mm = m["model"] as? String { model = mm }
            if let u = m["usage"] as? [String: Any] {
                input  &+= asUInt(u["input_tokens"])
                cacheR &+= asUInt(u["cache_read_input_tokens"])
                cacheW &+= asUInt(u["cache_creation_input_tokens"])
                output &+= asUInt(u["output_tokens"])
            }
        }
        return estimateCost(model: model, input: input, cacheRead: cacheR,
                            cacheWrite: cacheW, output: output)
    }

    // MARK: - Pricing

    /// Per-million-token prices. Approximate published rates. Cache read is
    /// 10× cheaper than fresh input; cache write is 1.25× input.
    private static let pricing: [(prefix: String, input: Double, output: Double)] = [
        ("claude-opus-4",     15.00, 75.00),
        ("claude-opus-3",     15.00, 75.00),
        ("claude-sonnet-4",    3.00, 15.00),
        ("claude-sonnet-3",    3.00, 15.00),
        ("claude-haiku-4",     1.00,  5.00),
        ("claude-haiku-3",     0.80,  4.00)
    ]

    private func estimateCost(model: String?,
                              input: UInt64, cacheRead: UInt64,
                              cacheWrite: UInt64, output: UInt64) -> Double {
        let (inP, outP) = pricePerM(for: model)
        let inputCost      = Double(input)      / 1_000_000 * inP
        let cacheReadCost  = Double(cacheRead)  / 1_000_000 * (inP * 0.1)
        let cacheWriteCost = Double(cacheWrite) / 1_000_000 * (inP * 1.25)
        let outputCost     = Double(output)     / 1_000_000 * outP
        return inputCost + cacheReadCost + cacheWriteCost + outputCost
    }

    private func pricePerM(for model: String?) -> (Double, Double) {
        let m = model ?? "claude-sonnet-4"
        for entry in Self.pricing where m.hasPrefix(entry.prefix) {
            return (entry.input, entry.output)
        }
        return (3.0, 15.0) // Sonnet-ish default
    }

    private func todayDateString() -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = "yyyy-MM-dd"
        f.timeZone = TimeZone.current
        return f.string(from: Date())
    }
}

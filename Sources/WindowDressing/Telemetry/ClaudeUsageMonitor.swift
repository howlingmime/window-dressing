import Foundation
import Combine

/// Watches `~/.claude/` for the current session's token usage and overall
/// daily activity. Pure file-system polling — no network, no API key.
@MainActor
final class ClaudeUsageMonitor: ObservableObject {
    struct Snapshot: Sendable {
        var sessionId: String?
        var sessionProject: String?         // e.g. "window-dressing"
        var sessionInput: UInt64 = 0        // non-cached input tokens
        var sessionCacheCreate: UInt64 = 0
        var sessionCacheRead: UInt64 = 0
        var sessionOutput: UInt64 = 0
        var sessionMessages: Int = 0
        var sessionToolCalls: Int = 0
        var sessionUpdatedAt: Date?

        var todayMessages: Int = 0
        var todaySessions: Int = 0
        var todayToolCalls: Int = 0

        var totalTokens: UInt64 {
            sessionInput &+ sessionCacheCreate &+ sessionCacheRead &+ sessionOutput
        }
    }

    @Published private(set) var snapshot = Snapshot()

    private var timer: Timer?
    private var activeFile: URL?
    private var activeOffset: UInt64 = 0
    private var activeMTime: Date?
    private let claudeRoot = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude")

    func start() {
        guard timer == nil else { return }
        tick()
        timer = Timer.scheduledTimer(withTimeInterval: 4.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        var snap = Snapshot()
        // 1) Find the most-recently-modified session jsonl
        if let (url, project, mtime) = findActiveSession() {
            if activeFile != url {
                activeFile = url
                activeOffset = 0
                activeMTime = nil
                // Reset session totals — new session detected
                snapshot = Snapshot(sessionId: url.deletingPathExtension().lastPathComponent,
                                    sessionProject: project,
                                    sessionUpdatedAt: mtime,
                                    todayMessages: snapshot.todayMessages,
                                    todaySessions: snapshot.todaySessions,
                                    todayToolCalls: snapshot.todayToolCalls)
            }
            if activeMTime != mtime {
                activeMTime = mtime
                // Incrementally read new lines
                ingestNewLines(from: url, intoBase: &snapshot, project: project)
            }
            snap = snapshot // keep accumulated session
            snap.sessionUpdatedAt = mtime
        }

        // 2) Today's totals from stats-cache.json (computed daily by Claude Code)
        if let s = readTodayStats() {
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
            // File was truncated/rotated — start over
            activeOffset = 0
            try? h.seek(toOffset: 0)
            snap = Snapshot(sessionId: snap.sessionId,
                            sessionProject: project,
                            sessionUpdatedAt: snap.sessionUpdatedAt,
                            todayMessages: snap.todayMessages,
                            todaySessions: snap.todaySessions,
                            todayToolCalls: snap.todayToolCalls)
        }
        let data = (try? h.readToEnd()) ?? Data()
        if data.isEmpty { return }
        let endOffset = activeOffset &+ UInt64(data.count)

        // Process complete lines only — keep trailing partial line for next tick.
        var consumed: UInt64 = 0
        var search = data.startIndex
        while let nl = data[search..<data.endIndex].firstIndex(of: 0x0A) {
            let lineData = data[search..<nl]
            consume(lineData: lineData, into: &snap, project: project)
            consumed = UInt64(nl - data.startIndex + 1)
            search = data.index(after: nl)
        }
        // Move offset forward only past the bytes we actually consumed
        activeOffset &+= consumed
        _ = endOffset // (suppressed — left for clarity)
    }

    private func consume(lineData: Data, into snap: inout Snapshot, project: String) {
        guard !lineData.isEmpty,
              let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any]
        else { return }

        let type = obj["type"] as? String

        if type == "user" {
            snap.sessionMessages += 1
            // Tool results live in user messages — count them as tool calls done
            if let m = obj["message"] as? [String: Any],
               let arr = m["content"] as? [[String: Any]] {
                for c in arr where (c["type"] as? String) == "tool_result" {
                    snap.sessionToolCalls += 1
                }
            }
        } else if type == "assistant" {
            snap.sessionMessages += 1
            if let m = obj["message"] as? [String: Any] {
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

    private func readTodayStats() -> TodayStats? {
        let url = claudeRoot.appendingPathComponent("stats-cache.json")
        guard let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let arr = json["dailyActivity"] as? [[String: Any]]
        else { return nil }
        let today = ISO8601DateFormatter.dateOnly(Date())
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
}

private extension ISO8601DateFormatter {
    static func dateOnly(_ d: Date) -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = "yyyy-MM-dd"
        f.timeZone = TimeZone.current
        return f.string(from: d)
    }
}

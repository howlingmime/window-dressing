import AppKit
import SwiftUI

/// Global mouse-down monitor that, when the configured modifier keys are
/// held, identifies the window under the cursor and shows a popover with
/// detailed per-process telemetry.
@MainActor
final class HotkeyInspector {
    private let processMonitor: ProcessMonitor
    private let system: SystemMonitor
    private let settings: AppSettings

    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var globalKeyMonitor: Any?
    private var localKeyMonitor: Any?
    private var popoverWindow: InspectorPopoverWindow?

    /// Track double-tap of modifier keys → sticky mode toggle on the popover.
    private var lastModifierTapTime: TimeInterval = 0

    init(processMonitor: ProcessMonitor, system: SystemMonitor, settings: AppSettings) {
        self.processMonitor = processMonitor
        self.system = system
        self.settings = settings
    }

    func start() {
        guard globalMouseMonitor == nil else { return }
        let mouseMask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: mouseMask) { [weak self] ev in
            Task { @MainActor in self?.handle(event: ev) }
        }
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: mouseMask) { [weak self] ev in
            Task { @MainActor in self?.handle(event: ev) }
            return ev
        }
        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] ev in
            Task { @MainActor in self?.handleKey(ev) }
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] ev in
            Task { @MainActor in self?.handleKey(ev) }
            return ev
        }
    }

    func stop() {
        for m in [globalMouseMonitor, localMouseMonitor, globalKeyMonitor, localKeyMonitor] {
            if let m { NSEvent.removeMonitor(m) }
        }
        globalMouseMonitor = nil; localMouseMonitor = nil
        globalKeyMonitor = nil; localKeyMonitor = nil
        popoverWindow?.close()
        popoverWindow = nil
    }

    func settingsChanged() { /* read live */ }

    private func handleKey(_ event: NSEvent) {
        if event.type == .keyDown && event.keyCode == 53 {
            popoverWindow?.dismiss()
            return
        }
        // Double-tap any of the inspector modifiers within 350 ms = pin sticky
        if event.type == .flagsChanged,
           popoverWindow?.isVisible == true,
           !event.modifierFlags.intersection(settings.inspectorModifiers).isEmpty {
            let now = Date().timeIntervalSince1970
            if now - lastModifierTapTime < 0.35 {
                popoverWindow?.setSticky(true)
            }
            lastModifierTapTime = now
        }
    }

    private func handle(event: NSEvent) {
        let required = settings.inspectorModifiers
        let modsHeld = !required.isEmpty &&
            event.modifierFlags.intersection(.deviceIndependentFlagsMask).isSuperset(of: required)

        if event.type == .rightMouseDown || !modsHeld {
            popoverWindow?.dismiss()
            return
        }

        let screenPt = NSEvent.mouseLocation
        guard let info = windowInfoAt(point: screenPt) else { return }
        showPopover(for: info, at: screenPt)
    }

    // MARK: - Window-under-cursor

    struct WindowInfo {
        var pid: pid_t
        var ownerName: String
        var windowTitle: String
        var frame: CGRect
        var layer: Int
        var windowCount: Int
    }

    private func windowInfoAt(point: NSPoint) -> WindowInfo? {
        guard let raw = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                   kCGNullWindowID) as? [[String: Any]]
        else { return nil }
        guard let primary = NSScreen.screens.first else { return nil }
        let primaryHeight = primary.frame.height
        var matched: (pid: pid_t, owner: String, title: String, frame: CGRect, layer: Int)?
        var perPidCount: [pid_t: Int] = [:]
        for dict in raw {
            let pid = (dict[kCGWindowOwnerPID as String] as? Int).map(pid_t.init) ?? 0
            if pid == ProcessInfo.processInfo.processIdentifier { continue }
            let layer = (dict[kCGWindowLayer as String] as? Int) ?? 0
            if layer != 0 { continue }
            perPidCount[pid, default: 0] += 1
            if matched != nil { continue }
            guard let bounds = dict[kCGWindowBounds as String] as? [String: CGFloat] else { continue }
            let cgRect = CGRect(x: bounds["X"] ?? 0,
                                y: bounds["Y"] ?? 0,
                                width: bounds["Width"] ?? 0,
                                height: bounds["Height"] ?? 0)
            let appKit = CGRect(x: cgRect.minX,
                                y: primaryHeight - cgRect.maxY,
                                width: cgRect.width,
                                height: cgRect.height)
            if appKit.contains(point) {
                let owner = (dict[kCGWindowOwnerName as String] as? String) ?? "Unknown"
                let title = (dict[kCGWindowName as String] as? String) ?? ""
                matched = (pid, owner, title, appKit, layer)
            }
        }
        guard let m = matched else { return nil }
        return WindowInfo(pid: m.pid, ownerName: m.owner,
                          windowTitle: m.title, frame: m.frame, layer: m.layer,
                          windowCount: perPidCount[m.pid] ?? 1)
    }

    private func showPopover(for info: WindowInfo, at point: NSPoint) {
        if popoverWindow == nil {
            popoverWindow = InspectorPopoverWindow(settings: settings)
        }
        let stat = processMonitor.sampleNow(pid: info.pid)
        let children = processMonitor.childrenStats(of: info.pid, limit: 5)
        popoverWindow?.present(info: info, stat: stat, children: children,
                               at: point, system: system.snapshot,
                               sticky: settings.stickyInspector)
    }
}

// MARK: - Popover

@MainActor
final class InspectorPopoverWindow: NSPanel {
    private let host: NSHostingView<InspectorPopoverView>
    private let model = InspectorPopoverModel()
    private let settings: AppSettings

    init(settings: AppSettings) {
        self.settings = settings
        let view = InspectorPopoverView(model: model, settings: settings)
        host = NSHostingView(rootView: view)
        super.init(contentRect: NSRect(x: 0, y: 0, width: 300, height: 320),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        contentView = host
        host.frame = NSRect(x: 0, y: 0, width: 300, height: 320)
    }

    func present(info: HotkeyInspector.WindowInfo,
                 stat: ProcessMonitor.ProcStat?,
                 children: [ProcessMonitor.ProcStat],
                 at point: NSPoint,
                 system: SystemMonitor.Snapshot,
                 sticky: Bool) {
        model.update(info: info, stat: stat, children: children, system: system,
                     sticky: sticky,
                     onActivityMonitor: { [weak self] pid in self?.openActivityMonitor(pid: pid) },
                     onCopy: { [weak self] in self?.copyToClipboard() })
        let size = host.fittingSize
        let h = max(220, size.height + 16)
        let w: CGFloat = 300
        var origin = NSPoint(x: point.x + 14, y: point.y - h - 8)
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? NSScreen.main {
            let f = screen.visibleFrame
            origin.x = min(max(origin.x, f.minX + 4), f.maxX - w - 4)
            origin.y = min(max(origin.y, f.minY + 4), f.maxY - h - 4)
        }
        setFrame(NSRect(origin: origin, size: NSSize(width: w, height: h)), display: true)
        orderFrontRegardless()
        NSObject.cancelPreviousPerformRequests(withTarget: self)
        if !sticky {
            perform(#selector(dismiss), with: nil, afterDelay: 4.0)
        }
    }

    @objc func dismiss() {
        NSObject.cancelPreviousPerformRequests(withTarget: self)
        orderOut(nil)
    }

    func setSticky(_ on: Bool) {
        model.sticky = on
        if on { NSObject.cancelPreviousPerformRequests(withTarget: self) }
    }

    private func openActivityMonitor(pid: pid_t) {
        // Best-effort: just launch Activity Monitor. There's no public URL
        // scheme that selects a specific PID, but having it open in one click
        // is still a big quality-of-life win.
        let url = URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app")
        NSWorkspace.shared.open(url)
        _ = pid
    }

    private func copyToClipboard() {
        let text = model.asPlainText()
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    override func mouseDown(with event: NSEvent)      { dismiss() }
    override func rightMouseDown(with event: NSEvent) { dismiss() }
}

@MainActor
final class InspectorPopoverModel: ObservableObject {
    @Published var ownerName: String = ""
    @Published var pid: pid_t = 0
    @Published var windowTitle: String = ""
    @Published var windowCount: Int = 1
    @Published var cpuPercent: Double = 0
    @Published var memoryBytes: UInt64 = 0
    @Published var threads: Int = 0
    @Published var diskBytesPerSec: Double = 0
    @Published var energyImpact: Double = 0
    @Published var systemCPU: Double = 0
    @Published var systemMemoryFraction: Double = 0
    @Published var frame: CGRect = .zero
    @Published var children: [ChildRow] = []
    @Published var sticky: Bool = false
    @Published var appIcon: NSImage?

    var onActivityMonitor: ((pid_t) -> Void)?
    var onCopy: (() -> Void)?

    struct ChildRow: Identifiable {
        let id: pid_t
        let name: String
        let cpuPercent: Double
    }

    func update(info: HotkeyInspector.WindowInfo,
                stat: ProcessMonitor.ProcStat?,
                children: [ProcessMonitor.ProcStat],
                system: SystemMonitor.Snapshot,
                sticky: Bool,
                onActivityMonitor: @escaping (pid_t) -> Void,
                onCopy: @escaping () -> Void) {
        ownerName = info.ownerName
        pid = info.pid
        windowTitle = info.windowTitle.isEmpty ? "(untitled)" : info.windowTitle
        windowCount = max(1, info.windowCount)
        cpuPercent = stat?.cpuPercent ?? 0
        memoryBytes = stat?.residentBytes ?? 0
        threads = stat?.threads ?? 0
        diskBytesPerSec = stat?.diskBytesPerSec ?? 0
        energyImpact = stat?.energyImpact ?? 0
        systemCPU = system.cpuPercent
        systemMemoryFraction = system.memoryUsedFraction
        frame = info.frame
        self.sticky = sticky
        self.onActivityMonitor = onActivityMonitor
        self.onCopy = onCopy
        self.children = children.map {
            ChildRow(id: $0.pid, name: $0.name, cpuPercent: $0.cpuPercent)
        }
        appIcon = NSRunningApplication(processIdentifier: info.pid)?.icon
    }

    func asPlainText() -> String {
        var lines: [String] = []
        lines.append("\(ownerName) (pid \(pid))")
        lines.append(windowTitle)
        lines.append("CPU:     \(String(format: "%.1f%%", cpuPercent))")
        lines.append("Memory:  \(byteString(memoryBytes))")
        lines.append("Threads: \(threads)")
        lines.append("Windows: \(windowCount)")
        lines.append("Disk:    \(rateString(diskBytesPerSec))")
        lines.append("Energy:  \(String(format: "%.1f", energyImpact))")
        if !children.isEmpty {
            lines.append("--- top children ---")
            for c in children {
                lines.append(String(format: "%-30s %5.1f%%", c.name as NSString, c.cpuPercent) as String)
            }
        }
        lines.append("System CPU: \(String(format: "%.0f%%", systemCPU))")
        lines.append("System RAM: \(String(format: "%.0f%%", systemMemoryFraction * 100))")
        return lines.joined(separator: "\n")
    }

    private func byteString(_ b: UInt64) -> String {
        let f = ByteCountFormatter()
        f.allowedUnits = [.useMB, .useGB]
        f.countStyle = .memory
        return f.string(fromByteCount: Int64(b))
    }

    private func rateString(_ bps: Double) -> String {
        let f = ByteCountFormatter()
        f.allowedUnits = [.useKB, .useMB]
        f.countStyle = .decimal
        return f.string(fromByteCount: Int64(bps)) + "/s"
    }
}

struct InspectorPopoverView: View {
    @ObservedObject var model: InspectorPopoverModel
    let settings: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                if let icon = model.appIcon {
                    Image(nsImage: icon).resizable()
                        .frame(width: 24, height: 24)
                        .cornerRadius(4)
                }
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text(model.ownerName)
                            .font(.system(.headline, design: .monospaced))
                            .foregroundStyle(settings.foregroundColor)
                        if model.sticky {
                            Text("📌")
                                .font(.caption)
                        }
                    }
                    Text("pid \(Int(model.pid)) • \(model.windowCount) win")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(settings.foregroundColor.opacity(0.7))
                }
                Spacer()
            }
            Text(model.windowTitle)
                .font(.system(.caption, design: .monospaced))
                .lineLimit(1)
                .foregroundStyle(.white.opacity(0.85))

            Divider().background(settings.foregroundColor.opacity(0.3))

            row("CPU",      String(format: "%.1f%%", model.cpuPercent))
            row("Memory",   formatBytes(model.memoryBytes))
            row("Threads",  "\(model.threads)")
            row("Disk I/O", formatRate(model.diskBytesPerSec))
            row("Energy",   String(format: "%.1f", model.energyImpact))
            row("Frame",    String(format: "%.0f×%.0f", model.frame.width, model.frame.height))

            if !model.children.isEmpty {
                Divider().background(settings.foregroundColor.opacity(0.3))
                Text("Top children")
                    .font(.system(.caption2, design: .monospaced).weight(.semibold))
                    .foregroundStyle(settings.foregroundColor.opacity(0.7))
                ForEach(model.children) { c in
                    HStack {
                        Text(c.name)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(settings.foregroundColor.opacity(0.8))
                            .lineLimit(1)
                        Spacer()
                        Text(String(format: "%.1f%%", c.cpuPercent))
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(settings.foregroundColor)
                    }
                }
            }

            Divider().background(settings.foregroundColor.opacity(0.3))

            row("System CPU",  String(format: "%.0f%%", model.systemCPU))
            row("System RAM",  String(format: "%.0f%%", model.systemMemoryFraction * 100))

            HStack(spacing: 6) {
                Button("Activity Monitor") { model.onActivityMonitor?(model.pid) }
                Button("Copy") { model.onCopy?() }
                Spacer()
            }
            .buttonStyle(.borderless)
            .font(.caption)
            .foregroundStyle(settings.foregroundColor.opacity(0.8))
            .padding(.top, 2)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(settings.backgroundColor.opacity(0.92))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(settings.foregroundColor.opacity(0.6), lineWidth: 1)
                )
        )
    }

    @ViewBuilder
    private func row(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(settings.foregroundColor.opacity(0.7))
            Spacer()
            Text(value).foregroundStyle(settings.foregroundColor)
        }
        .font(.system(.caption, design: .monospaced))
    }

    private func formatBytes(_ b: UInt64) -> String {
        let f = ByteCountFormatter()
        f.allowedUnits = [.useMB, .useGB]
        f.countStyle = .memory
        return f.string(fromByteCount: Int64(b))
    }

    private func formatRate(_ bps: Double) -> String {
        let f = ByteCountFormatter()
        f.allowedUnits = [.useKB, .useMB]
        f.countStyle = .decimal
        return f.string(fromByteCount: Int64(bps)) + "/s"
    }
}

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
        // Escape key → dismiss the popover (only if it's visible)
        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown]) { [weak self] ev in
            if ev.keyCode == 53 {
                Task { @MainActor in self?.popoverWindow?.dismiss() }
            }
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] ev in
            if ev.keyCode == 53 {
                Task { @MainActor in self?.popoverWindow?.dismiss() }
            }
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

    func settingsChanged() { /* modifiers read live at event time */ }

    private func handle(event: NSEvent) {
        let required = settings.inspectorModifiers
        let modsHeld = !required.isEmpty &&
            event.modifierFlags.intersection(.deviceIndependentFlagsMask).isSuperset(of: required)

        // Right-click never opens the inspector — it always dismisses.
        // Any click without the configured modifiers also dismisses if a
        // popover is showing. This way the popover behaves like a transient
        // tooltip you can flick away.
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
        var frame: CGRect           // AppKit screen coords (bottom-left origin)
        var layer: Int
    }

    private func windowInfoAt(point: NSPoint) -> WindowInfo? {
        // CGWindowList returns top-of-stack first. Coordinates from CG are
        // top-left origin on the primary display, so convert.
        guard let raw = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                   kCGNullWindowID) as? [[String: Any]]
        else { return nil }
        guard let primary = NSScreen.screens.first else { return nil }
        let primaryHeight = primary.frame.height
        for dict in raw {
            // Skip windows owned by ourselves (our floating panels)
            let pid = (dict[kCGWindowOwnerPID as String] as? Int).map(pid_t.init) ?? 0
            if pid == ProcessInfo.processInfo.processIdentifier { continue }
            let layer = (dict[kCGWindowLayer as String] as? Int) ?? 0
            // Skip menu bar / dock / etc. (layer != 0)
            if layer != 0 { continue }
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
                return WindowInfo(pid: pid, ownerName: owner,
                                  windowTitle: title, frame: appKit, layer: layer)
            }
        }
        return nil
    }

    private func showPopover(for info: WindowInfo, at point: NSPoint) {
        if popoverWindow == nil {
            popoverWindow = InspectorPopoverWindow(settings: settings)
        }
        let stat = processMonitor.sampleNow(pid: info.pid)
        popoverWindow?.present(info: info, stat: stat, at: point, system: system.snapshot)
    }
}

// MARK: - Popover window

@MainActor
final class InspectorPopoverWindow: NSPanel {
    private let host: NSHostingView<InspectorPopoverView>
    private let model = InspectorPopoverModel()
    private let settings: AppSettings

    init(settings: AppSettings) {
        self.settings = settings
        let view = InspectorPopoverView(model: model, settings: settings)
        host = NSHostingView(rootView: view)
        super.init(contentRect: NSRect(x: 0, y: 0, width: 280, height: 180),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        contentView = host
        host.frame = NSRect(x: 0, y: 0, width: 280, height: 180)
    }

    func present(info: HotkeyInspector.WindowInfo,
                 stat: ProcessMonitor.ProcStat?,
                 at point: NSPoint,
                 system: SystemMonitor.Snapshot) {
        model.update(info: info, stat: stat, system: system)
        // Re-fit to actual content size
        let size = host.fittingSize
        let h = max(160, size.height + 16)
        let w: CGFloat = 280
        // Place near the cursor but constrain to screen
        var origin = NSPoint(x: point.x + 14, y: point.y - h - 8)
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? NSScreen.main {
            let frame = screen.visibleFrame
            origin.x = min(max(origin.x, frame.minX + 4), frame.maxX - w - 4)
            origin.y = min(max(origin.y, frame.minY + 4), frame.maxY - h - 4)
        }
        setFrame(NSRect(origin: origin, size: NSSize(width: w, height: h)), display: true)
        orderFrontRegardless()
        // Auto-dismiss after 4s of no further triggers
        NSObject.cancelPreviousPerformRequests(withTarget: self)
        perform(#selector(dismiss), with: nil, afterDelay: 4.0)
    }

    @objc func dismiss() {
        NSObject.cancelPreviousPerformRequests(withTarget: self)
        orderOut(nil)
    }

    // Click on the popover itself dismisses it.
    override func mouseDown(with event: NSEvent)      { dismiss() }
    override func rightMouseDown(with event: NSEvent) { dismiss() }
}

@MainActor
final class InspectorPopoverModel: ObservableObject {
    @Published var ownerName: String = ""
    @Published var pid: pid_t = 0
    @Published var windowTitle: String = ""
    @Published var cpuPercent: Double = 0
    @Published var memoryBytes: UInt64 = 0
    @Published var threads: Int = 0
    @Published var systemCPU: Double = 0
    @Published var systemMemoryFraction: Double = 0
    @Published var frame: CGRect = .zero

    func update(info: HotkeyInspector.WindowInfo,
                stat: ProcessMonitor.ProcStat?,
                system: SystemMonitor.Snapshot) {
        ownerName = info.ownerName
        pid = info.pid
        windowTitle = info.windowTitle.isEmpty ? "(untitled)" : info.windowTitle
        cpuPercent = stat?.cpuPercent ?? 0
        memoryBytes = stat?.residentBytes ?? 0
        threads = stat?.threads ?? 0
        systemCPU = system.cpuPercent
        systemMemoryFraction = system.memoryUsedFraction
        frame = info.frame
    }
}

struct InspectorPopoverView: View {
    @ObservedObject var model: InspectorPopoverModel
    let settings: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(model.ownerName)
                    .font(.system(.headline, design: .monospaced))
                    .foregroundStyle(settings.foregroundColor)
                Spacer()
                Text("pid \(Int(model.pid))")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(settings.foregroundColor.opacity(0.7))
            }
            Text(model.windowTitle)
                .font(.system(.caption, design: .monospaced))
                .lineLimit(1)
                .foregroundStyle(.white.opacity(0.85))

            Divider().background(settings.foregroundColor.opacity(0.3))

            row("CPU",    String(format: "%.1f%%", model.cpuPercent))
            row("Memory", formatBytes(model.memoryBytes))
            row("Threads", "\(model.threads)")
            row("Frame",  String(format: "%.0f×%.0f", model.frame.width, model.frame.height))

            Divider().background(settings.foregroundColor.opacity(0.3))

            row("System CPU",  String(format: "%.0f%%", model.systemCPU))
            row("System RAM",  String(format: "%.0f%%", model.systemMemoryFraction * 100))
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
            Text(label)
                .foregroundStyle(settings.foregroundColor.opacity(0.7))
            Spacer()
            Text(value)
                .foregroundStyle(settings.foregroundColor)
        }
        .font(.system(.caption, design: .monospaced))
    }

    private func formatBytes(_ b: UInt64) -> String {
        let f = ByteCountFormatter()
        f.allowedUnits = [.useMB, .useGB]
        f.countStyle = .memory
        return f.string(fromByteCount: Int64(b))
    }
}

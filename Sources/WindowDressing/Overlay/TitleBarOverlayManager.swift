import AppKit
import SwiftUI

/// Owns one floating label per tracked window, positioned just inside the
/// title bar's right edge, showing the owning process's CPU%.
@MainActor
final class TitleBarOverlayManager {
    private let processMonitor: ProcessMonitor
    private let settings: AppSettings
    private let tracker = WindowTracker()
    private var labels: [WindowTracker.WindowKey: TitleBarLabelWindow] = [:]
    private var timer: Timer?

    init(processMonitor: ProcessMonitor, settings: AppSettings) {
        self.processMonitor = processMonitor
        self.settings = settings
    }

    func start() {
        guard timer == nil else { return }
        tick()
        timer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        for (_, w) in labels { w.close() }
        labels.removeAll()
    }

    func settingsChanged() {
        for (_, w) in labels { w.applySettings(settings) }
    }

    /// PIDs we currently care about — used to throttle ProcessMonitor sampling.
    func interestingPIDs() -> Set<pid_t> {
        Set(labels.keys.map { $0.pid })
    }

    private func tick() {
        guard Accessibility.isTrusted() else { return }
        var wins = tracker.enumerateWindows()
        if settings.labelsMainWindowOnly {
            wins = wins.filter { $0.isMain || $0.appWindowCount == 1 }
        }
        if settings.labelsHideOnFullscreen {
            wins = wins.filter { !$0.isFullscreen }
        }

        var seen: Set<WindowTracker.WindowKey> = []
        for w in wins {
            seen.insert(w.id)
            var cpu = processMonitor.stat(for: w.pid)?.cpuPercent ?? 0
            if settings.labelsAttributePerWindow, w.appWindowCount > 1 {
                cpu /= Double(w.appWindowCount)
            }
            let label = labels[w.id] ?? {
                let lw = TitleBarLabelWindow()
                lw.applySettings(settings)
                labels[w.id] = lw
                return lw
            }()
            label.update(cpu: cpu,
                         idleThreshold: settings.labelsIdleCPUThreshold,
                         axFrame: w.axFrame)
        }
        for (key, win) in labels where !seen.contains(key) {
            win.close()
            labels.removeValue(forKey: key)
        }
    }
}

@MainActor
final class TitleBarLabelWindow: NSPanel {
    private let label = NSTextField(labelWithString: "")
    private var settingsRef: AppSettings?
    private var baseAlpha: Double = 0.9

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 64, height: 16),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .floating
        ignoresMouseEvents = true
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        hidesOnDeactivate = false

        label.font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
        label.alignment = .right
        label.textColor = NSColor(hex: "00FF41")
        label.backgroundColor = NSColor.black.withAlphaComponent(0.35)
        label.drawsBackground = true
        label.wantsLayer = true
        label.layer?.cornerRadius = 3
        label.usesSingleLineMode = true
        label.lineBreakMode = .byClipping

        let container = NSView()
        container.wantsLayer = true
        container.addSubview(label)
        contentView = container
        label.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            label.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            label.topAnchor.constraint(equalTo: container.topAnchor),
            label.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])
    }

    func applySettings(_ settings: AppSettings) {
        settingsRef = settings
        baseAlpha = settings.labelOpacity
        label.textColor = NSColor(hex: settings.foregroundHex) ?? NSColor(hex: "00FF41")
        label.backgroundColor = (NSColor(hex: settings.backgroundHex) ?? .black)
            .withAlphaComponent(settings.labelOpacity * 0.55)
        if let f = NSFont(name: settings.fontName, size: 10) {
            label.font = f
        }
        alphaValue = settings.labelOpacity
    }

    func update(cpu: Double, idleThreshold: Double, axFrame: CGRect) {
        let text: String
        switch cpu {
        case ..<10:   text = String(format: "%.1f%%", cpu)
        default:      text = String(format: "%.0f%%", cpu)
        }
        if label.stringValue != text { label.stringValue = text }
        label.sizeToFit()
        let labelSize = label.intrinsicContentSize
        let w = max(34, labelSize.width + 8)
        let h: CGFloat = 14
        let appKit = WindowTracker.appKitFrame(fromAX: axFrame)
        let inset: CGFloat = 6
        let origin = NSPoint(x: appKit.maxX - w - inset,
                             y: appKit.maxY - h - 4)
        setFrame(NSRect(origin: origin, size: NSSize(width: w, height: h)), display: true)

        // Idle fade: below threshold the label drops to ~25% of base alpha.
        let fade = cpu < idleThreshold ? 0.25 : 1.0
        alphaValue = baseAlpha * fade

        if !isVisible { orderFrontRegardless() }
    }
}

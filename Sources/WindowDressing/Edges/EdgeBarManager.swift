import AppKit
import SwiftUI

@MainActor
final class EdgeBarManager {
    enum Side { case left, right }

    private let system: SystemMonitor
    private let claude: ClaudeUsageMonitor
    private let settings: AppSettings

    private var windows: [EdgeBarWindow] = []
    private var hudWindow: HUDWindow?
    private var screenObserver: NSObjectProtocol?
    private var reduceMotionObserver: NSObjectProtocol?

    init(system: SystemMonitor, claude: ClaudeUsageMonitor, settings: AppSettings) {
        self.system = system
        self.claude = claude
        self.settings = settings
    }

    func start() {
        rebuild()
        if screenObserver == nil {
            screenObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification,
                object: nil, queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.rebuild() }
            }
        }
        if reduceMotionObserver == nil {
            reduceMotionObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
                object: nil, queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.rebuild() }
            }
        }
    }

    func stop() {
        for w in windows { w.close() }
        windows.removeAll()
        if let obs = screenObserver { NotificationCenter.default.removeObserver(obs) }
        if let obs = reduceMotionObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
        screenObserver = nil
        reduceMotionObserver = nil
        hudWindow?.close()
        hudWindow = nil
    }

    func settingsChanged() { rebuild() }

    func toggleHUD() {
        if let w = hudWindow, w.isVisible {
            w.orderOut(nil)
            return
        }
        if hudWindow == nil {
            hudWindow = HUDWindow(system: system, claude: claude, settings: settings)
        }
        hudWindow?.present()
    }

    private func rebuild() {
        for w in windows { w.close() }
        windows.removeAll()
        for screen in NSScreen.screens {
            let displayID = (screen.deviceDescription[
                NSDeviceDescriptionKey("NSScreenNumber")
            ] as? NSNumber)?.uint32Value ?? 0
            // Per-screen kill switch
            if let mask = settings.enabledDisplayIDs, !mask.contains(displayID) { continue }

            if settings.leftBarEnabled {
                let w = makeWindow(side: .left, mode: settings.leftBarMode, screen: screen)
                w.orderFrontRegardless()
                windows.append(w)
            }
            if settings.rightBarEnabled {
                let w = makeWindow(side: .right, mode: settings.rightBarMode, screen: screen)
                w.orderFrontRegardless()
                windows.append(w)
            }
        }
    }

    private func makeWindow(side: Side, mode: AppSettings.EdgeBarMode, screen: NSScreen) -> EdgeBarWindow {
        EdgeBarWindow(side: side, mode: mode, screen: screen,
                      system: system, claude: claude, settings: settings,
                      onClick: { [weak self] in self?.toggleHUD() })
    }
}

@MainActor
final class EdgeBarWindow: NSPanel {
    private let settings: AppSettings
    private let hostView: NSHostingView<EdgeBarContent>
    private let onClick: () -> Void

    init(side: EdgeBarManager.Side,
         mode: AppSettings.EdgeBarMode,
         screen: NSScreen,
         system: SystemMonitor,
         claude: ClaudeUsageMonitor,
         settings: AppSettings,
         onClick: @escaping () -> Void) {
        self.settings = settings
        self.onClick = onClick

        let width = max(2, min(9, CGFloat(settings.edgeBarWidth)))
        let frame = screen.frame
        // Compute insets: respect menu bar and dock by subtracting the
        // difference between full frame and visibleFrame on those edges.
        let visible = screen.visibleFrame
        let menuBarHeight: CGFloat = settings.edgeBarRespectMenuBar
            ? max(0, frame.maxY - visible.maxY) : 0
        let dockReserve: CGFloat = settings.edgeBarRespectDock
            ? max(0, visible.minY - frame.minY) : 0

        let topInset    = CGFloat(settings.edgeBarTopInset)    + menuBarHeight
        let bottomInset = CGFloat(settings.edgeBarBottomInset) + dockReserve

        let usableHeight = max(40, frame.height - topInset - bottomInset)
        let rect: NSRect
        switch side {
        case .left:
            rect = NSRect(x: frame.minX, y: frame.minY + bottomInset,
                          width: width, height: usableHeight)
        case .right:
            rect = NSRect(x: frame.maxX - width, y: frame.minY + bottomInset,
                          width: width, height: usableHeight)
        }

        let content = EdgeBarContent(system: system, claude: claude,
                                     settings: settings, mode: mode)
        hostView = NSHostingView(rootView: content)

        super.init(contentRect: rect,
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .statusBar
        ignoresMouseEvents = false
        alphaValue = settings.edgeBarOpacity
        collectionBehavior = [.canJoinAllSpaces, .stationary,
                              .fullScreenAuxiliary, .ignoresCycle]
        hidesOnDeactivate = false
        contentView = hostView
        hostView.frame = NSRect(origin: .zero, size: rect.size)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func mouseDown(with event: NSEvent) {
        onClick()
    }
}

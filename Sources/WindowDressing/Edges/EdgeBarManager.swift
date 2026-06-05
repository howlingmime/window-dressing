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
    }

    func stop() {
        for w in windows { w.close() }
        windows.removeAll()
        if let obs = screenObserver { NotificationCenter.default.removeObserver(obs) }
        screenObserver = nil
        hudWindow?.close()
        hudWindow = nil
    }

    func settingsChanged() {
        // Width changed → tear down and rebuild for correct frame.
        rebuild()
    }

    private func rebuild() {
        for w in windows { w.close() }
        windows.removeAll()
        for screen in NSScreen.screens {
            if settings.leftBarEnabled {
                let w = makeWindow(side: .left, screen: screen)
                w.orderFrontRegardless()
                windows.append(w)
            }
            if settings.rightBarEnabled {
                let w = makeWindow(side: .right, screen: screen)
                w.orderFrontRegardless()
                windows.append(w)
            }
        }
    }

    private func makeWindow(side: Side, screen: NSScreen) -> EdgeBarWindow {
        let w = EdgeBarWindow(side: side, screen: screen,
                              system: system, claude: claude, settings: settings,
                              onClick: { [weak self] in self?.toggleHUD() })
        return w
    }

    private func toggleHUD() {
        if let w = hudWindow, w.isVisible {
            w.orderOut(nil)
            return
        }
        if hudWindow == nil {
            hudWindow = HUDWindow(system: system, claude: claude, settings: settings)
        }
        hudWindow?.present()
    }
}

@MainActor
final class EdgeBarWindow: NSPanel {
    private let side: EdgeBarManager.Side
    private let settings: AppSettings
    private let hostView: NSHostingView<EdgeBarContent>
    private let onClick: () -> Void

    init(side: EdgeBarManager.Side,
         screen: NSScreen,
         system: SystemMonitor,
         claude: ClaudeUsageMonitor,
         settings: AppSettings,
         onClick: @escaping () -> Void) {
        self.side = side
        self.settings = settings
        self.onClick = onClick

        let width = max(2, min(9, CGFloat(settings.edgeBarWidth)))
        let frame = screen.frame
        let rect: NSRect
        switch side {
        case .left:
            rect = NSRect(x: frame.minX, y: frame.minY,
                          width: width, height: frame.height)
        case .right:
            rect = NSRect(x: frame.maxX - width, y: frame.minY,
                          width: width, height: frame.height)
        }

        let content = EdgeBarContent(system: system, claude: claude, settings: settings)
        hostView = NSHostingView(rootView: content)

        super.init(contentRect: rect,
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .statusBar
        ignoresMouseEvents = false       // we want the click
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

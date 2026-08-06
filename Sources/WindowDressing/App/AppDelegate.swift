import AppKit
import SwiftUI
import Combine
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let settings = AppSettings.shared

    private var statusItem: NSStatusItem?
    private var settingsWindow: NSWindow?
    private var aboutWindow: NSWindow?
    private var permissionTimer: Timer?
    private var processThrottleTimer: Timer?

    private var labelsMenuItem: NSMenuItem?
    private var edgesMenuItem: NSMenuItem?
    private var inspectorMenuItem: NSMenuItem?
    private var permissionMenuItem: NSMenuItem?
    private var loginItemMenu: NSMenuItem?

    let systemMonitor = SystemMonitor()
    let processMonitor = ProcessMonitor()
    let claudeMonitor = ClaudeUsageMonitor()

    private(set) var overlayManager: TitleBarOverlayManager?
    private(set) var inspector: HotkeyInspector?
    private(set) var edgeBars: EdgeBarManager?
    private(set) var hudHotkey: HUDHotkey?

    func applicationDidFinishLaunching(_ notification: Notification) {
        installStatusItem()
        syncLoginItemFromSettings()
        startMonitors()
        startFeatures()
        watchAccessibilityPermission()
        startProcessThrottle()
    }

    // MARK: - Status item / menu

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let btn = item.button {
            // SF Symbol — falls back to text if unavailable.
            if let img = NSImage(systemSymbolName: "rectangle.split.3x1", accessibilityDescription: "Window Dressing") {
                img.isTemplate = true
                btn.image = img
            } else {
                btn.title = "▮"
            }
            btn.toolTip = "Window Dressing"
        }
        item.menu = buildMenu()
        statusItem = item
        refreshStatusItem()
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        let title = NSMenuItem(title: "Window Dressing", action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)
        menu.addItem(.separator())

        let labels = NSMenuItem(title: "Per-window CPU labels",
                                action: #selector(toggleLabels), keyEquivalent: "")
        labels.target = self
        labelsMenuItem = labels
        menu.addItem(labels)

        let edges = NSMenuItem(title: "Edge bars",
                               action: #selector(toggleEdges), keyEquivalent: "")
        edges.target = self
        edgesMenuItem = edges
        menu.addItem(edges)

        let inspect = NSMenuItem(title: "Hotkey inspector",
                                 action: #selector(toggleInspector), keyEquivalent: "")
        inspect.target = self
        inspectorMenuItem = inspect
        menu.addItem(inspect)

        menu.addItem(.separator())

        let hud = NSMenuItem(title: "Toggle HUD",
                             action: #selector(toggleHUDAction), keyEquivalent: "h")
        hud.keyEquivalentModifierMask = [.command, .option, .control]
        hud.target = self
        menu.addItem(hud)

        let loginItem = NSMenuItem(title: "Launch at login",
                                   action: #selector(toggleLoginItem), keyEquivalent: "")
        loginItem.target = self
        loginItemMenu = loginItem
        menu.addItem(loginItem)

        menu.addItem(.separator())

        let permission = NSMenuItem(title: "Accessibility access…",
                                    action: #selector(openAccessibilityPrefs), keyEquivalent: "")
        permission.target = self
        permissionMenuItem = permission
        menu.addItem(permission)

        let settingsItem = NSMenuItem(title: "Settings…",
                                      action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let about = NSMenuItem(title: "About Window Dressing",
                               action: #selector(openAbout), keyEquivalent: "")
        about.target = self
        menu.addItem(about)

        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit Window Dressing",
                              action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
        return menu
    }

    private func refreshStatusItem() {
        labelsMenuItem?.state    = settings.showTitleBarLabels ? .on : .off
        edgesMenuItem?.state     = settings.showEdgeBars       ? .on : .off
        inspectorMenuItem?.state = settings.inspectorEnabled   ? .on : .off
        loginItemMenu?.state     = settings.launchAtLogin      ? .on : .off
        let trusted = Accessibility.isTrusted()
        permissionMenuItem?.title = trusted ? "Accessibility: granted ✓" : "Grant Accessibility access…"
        if let btn = statusItem?.button {
            let symbol = trusted ? "rectangle.split.3x1" : "rectangle.split.3x1.slash"
            if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) {
                img.isTemplate = true
                btn.image = img
            }
        }
    }

    @objc private func toggleLabels()    { settings.showTitleBarLabels.toggle(); startFeatures(); applySettings() }
    @objc private func toggleEdges()     { settings.showEdgeBars.toggle();       startFeatures(); applySettings() }
    @objc private func toggleInspector() { settings.inspectorEnabled.toggle();   startFeatures(); applySettings() }
    @objc private func toggleHUDAction() { edgeBars?.toggleHUD() }

    @objc private func toggleLoginItem() {
        settings.launchAtLogin.toggle()
        syncLoginItemFromSettings()
        applySettings()
    }

    @objc private func openAccessibilityPrefs() {
        Accessibility.requestAndOpenPrefs()
    }

    @objc private func openSettings() {
        if let win = settingsWindow {
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let view = SettingsView(settings: settings,
                                onChange: { [weak self] in self?.applySettings() })
        let host = NSHostingController(rootView: view)
        let win = NSWindow(contentViewController: host)
        win.title = "Window Dressing — Settings"
        win.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        win.isReleasedWhenClosed = false
        win.setContentSize(NSSize(width: 480, height: 720))
        win.center()
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow = win
    }

    @objc private func openAbout() {
        if let w = aboutWindow {
            w.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let host = NSHostingController(rootView: AboutView())
        let w = NSWindow(contentViewController: host)
        w.title = "About Window Dressing"
        w.styleMask = [.titled, .closable, .miniaturizable]
        w.isReleasedWhenClosed = false
        w.setContentSize(NSSize(width: 380, height: 240))
        w.center()
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        aboutWindow = w
    }

    // MARK: - Features

    private func startMonitors() {
        systemMonitor.start()
        processMonitor.start()
        claudeMonitor.start()
    }

    private func startFeatures() {
        if settings.showTitleBarLabels {
            if overlayManager == nil {
                overlayManager = TitleBarOverlayManager(processMonitor: processMonitor,
                                                       settings: settings)
            }
            overlayManager?.start()
        } else {
            overlayManager?.stop()
        }

        if settings.showEdgeBars {
            if edgeBars == nil {
                edgeBars = EdgeBarManager(system: systemMonitor,
                                          claude: claudeMonitor,
                                          settings: settings)
            }
            edgeBars?.start()
        } else {
            edgeBars?.stop()
        }

        if settings.inspectorEnabled {
            if inspector == nil {
                inspector = HotkeyInspector(processMonitor: processMonitor,
                                            system: systemMonitor,
                                            settings: settings)
            }
            inspector?.start()
        } else {
            inspector?.stop()
        }

        if settings.hudHotkeyEnabled {
            if hudHotkey == nil {
                hudHotkey = HUDHotkey(settings: settings) { [weak self] in
                    self?.edgeBars?.toggleHUD()
                }
            }
            hudHotkey?.start()
        } else {
            hudHotkey?.stop()
        }
    }

    private func applySettings() {
        settings.save()
        overlayManager?.settingsChanged()
        edgeBars?.settingsChanged()
        inspector?.settingsChanged()
        hudHotkey?.settingsChanged()
        refreshStatusItem()
    }

    // MARK: - Throttle ProcessMonitor to PIDs that own visible windows

    private func startProcessThrottle() {
        // Every 2 seconds, push the current "interesting" PID set into
        // ProcessMonitor so it only samples what the labels are tracking.
        processThrottleTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.settings.showTitleBarLabels, let mgr = self.overlayManager {
                    let s = mgr.interestingPIDs()
                    self.processMonitor.interestingPIDs = s.isEmpty ? nil : s
                } else {
                    self.processMonitor.interestingPIDs = nil
                }
            }
        }
    }

    // MARK: - Launch at login

    private func syncLoginItemFromSettings() {
        let svc = SMAppService.mainApp
        do {
            if settings.launchAtLogin {
                if svc.status != .enabled { try svc.register() }
            } else {
                if svc.status == .enabled { try svc.unregister() }
            }
        } catch {
            // If it fails (e.g. signature mismatch), flip the toggle back so
            // the menu state matches reality.
            settings.launchAtLogin = (svc.status == .enabled)
        }
    }

    // MARK: - Accessibility watcher

    private func watchAccessibilityPermission() {
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshStatusItem() }
        }
        if !Accessibility.isTrusted() {
            Accessibility.requestAndOpenPrefs()
        }
    }
}

struct AboutView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                if let img = NSImage(systemSymbolName: "rectangle.split.3x1", accessibilityDescription: nil) {
                    Image(nsImage: img)
                        .resizable().frame(width: 48, height: 48)
                        .foregroundStyle(.green)
                }
                VStack(alignment: .leading) {
                    Text("Window Dressing").font(.title2).bold()
                    Text("v\(version) (build \(build))")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }
            Divider()
            Text("A macOS menu-bar agent that decorates your screen with live system and Claude Code telemetry.")
            Text("Per-window CPU labels • Modifier-click inspector • Matrix-rain edge bars.")
                .font(.caption).foregroundStyle(.secondary)
            Spacer()
        }
        .padding(16)
        .frame(width: 380, alignment: .leading)
    }

    private var version: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "?"
    }
    private var build: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "?"
    }
}

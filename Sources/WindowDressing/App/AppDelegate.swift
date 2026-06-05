import AppKit
import SwiftUI
import Combine

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let settings = AppSettings.shared

    private var statusItem: NSStatusItem?
    private var settingsWindow: NSWindow?
    private var permissionTimer: Timer?

    private var labelsMenuItem: NSMenuItem?
    private var edgesMenuItem: NSMenuItem?
    private var inspectorMenuItem: NSMenuItem?
    private var permissionMenuItem: NSMenuItem?

    let systemMonitor = SystemMonitor()
    let processMonitor = ProcessMonitor()
    let claudeMonitor = ClaudeUsageMonitor()

    private(set) var overlayManager: TitleBarOverlayManager?
    private(set) var inspector: HotkeyInspector?
    private(set) var edgeBars: EdgeBarManager?

    func applicationDidFinishLaunching(_ notification: Notification) {
        installStatusItem()
        startMonitors()
        startFeatures()
        watchAccessibilityPermission()
    }

    // MARK: - Status item / menu

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.title = "▮"
        item.button?.toolTip = "Window Dressing"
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
                                action: #selector(toggleLabels),
                                keyEquivalent: "")
        labels.target = self
        labels.state = settings.showTitleBarLabels ? .on : .off
        labelsMenuItem = labels
        menu.addItem(labels)

        let edges = NSMenuItem(title: "Edge bars",
                               action: #selector(toggleEdges),
                               keyEquivalent: "")
        edges.target = self
        edges.state = settings.showEdgeBars ? .on : .off
        edgesMenuItem = edges
        menu.addItem(edges)

        let inspect = NSMenuItem(title: "Hotkey inspector",
                                 action: #selector(toggleInspector),
                                 keyEquivalent: "")
        inspect.target = self
        inspect.state = settings.inspectorEnabled ? .on : .off
        inspectorMenuItem = inspect
        menu.addItem(inspect)

        menu.addItem(.separator())

        let permission = NSMenuItem(title: "Accessibility access…",
                                    action: #selector(openAccessibilityPrefs),
                                    keyEquivalent: "")
        permission.target = self
        permissionMenuItem = permission
        menu.addItem(permission)

        let settingsItem = NSMenuItem(title: "Settings…",
                                      action: #selector(openSettings),
                                      keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit Window Dressing",
                              action: #selector(NSApplication.terminate(_:)),
                              keyEquivalent: "q")
        menu.addItem(quit)
        return menu
    }

    private func refreshStatusItem() {
        labelsMenuItem?.state    = settings.showTitleBarLabels ? .on : .off
        edgesMenuItem?.state     = settings.showEdgeBars       ? .on : .off
        inspectorMenuItem?.state = settings.inspectorEnabled   ? .on : .off
        let trusted = Accessibility.isTrusted()
        permissionMenuItem?.title = trusted ? "Accessibility: granted ✓" : "Grant Accessibility access…"
        statusItem?.button?.title = trusted ? "▮" : "▮!"
    }

    @objc private func toggleLabels() {
        settings.showTitleBarLabels.toggle()
        startFeatures()
        refreshStatusItem()
    }

    @objc private func toggleEdges() {
        settings.showEdgeBars.toggle()
        startFeatures()
        refreshStatusItem()
    }

    @objc private func toggleInspector() {
        settings.inspectorEnabled.toggle()
        startFeatures()
        refreshStatusItem()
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
        win.styleMask = [.titled, .closable, .miniaturizable]
        win.isReleasedWhenClosed = false
        win.setContentSize(NSSize(width: 420, height: 540))
        win.center()
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow = win
    }

    // MARK: - Features

    private func startMonitors() {
        systemMonitor.start()
        processMonitor.start()
        claudeMonitor.start()
    }

    private func startFeatures() {
        // Title bar labels
        if settings.showTitleBarLabels {
            if overlayManager == nil {
                overlayManager = TitleBarOverlayManager(processMonitor: processMonitor,
                                                       settings: settings)
            }
            overlayManager?.start()
        } else {
            overlayManager?.stop()
        }

        // Edge bars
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

        // Inspector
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
    }

    private func applySettings() {
        settings.save()
        overlayManager?.settingsChanged()
        edgeBars?.settingsChanged()
        inspector?.settingsChanged()
        refreshStatusItem()
    }

    // MARK: - Accessibility watcher

    private func watchAccessibilityPermission() {
        // Re-check periodically so we light up features the moment the user
        // grants permission, without forcing a restart.
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshStatusItem() }
        }
        if !Accessibility.isTrusted() {
            Accessibility.requestAndOpenPrefs()
        }
    }
}

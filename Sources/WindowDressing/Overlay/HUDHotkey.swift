import AppKit

/// Global hotkey that toggles the edge-bar HUD without needing the menu bar
/// or clicking an edge bar. Uses an `NSEvent` monitor — works whether or not
/// the app is frontmost.
@MainActor
final class HUDHotkey {
    private let settings: AppSettings
    private let onToggle: () -> Void
    private var globalMonitor: Any?
    private var localMonitor: Any?

    init(settings: AppSettings, onToggle: @escaping () -> Void) {
        self.settings = settings
        self.onToggle = onToggle
    }

    func start() {
        guard globalMonitor == nil else { return }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown]) { [weak self] ev in
            Task { @MainActor in self?.handle(ev) }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] ev in
            Task { @MainActor in self?.handle(ev) }
            return ev
        }
    }

    func stop() {
        for m in [globalMonitor, localMonitor] {
            if let m { NSEvent.removeMonitor(m) }
        }
        globalMonitor = nil; localMonitor = nil
    }

    func settingsChanged() { /* read live */ }

    private func handle(_ ev: NSEvent) {
        guard settings.hudHotkeyEnabled else { return }
        let required = settings.hudHotkeyModifiers
        guard !required.isEmpty,
              ev.modifierFlags.intersection(.deviceIndependentFlagsMask).isSuperset(of: required)
        else { return }
        guard ev.keyCode == settings.hudHotkeyKeyCode else { return }
        onToggle()
    }
}

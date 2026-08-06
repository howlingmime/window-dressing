import AppKit
import ApplicationServices

/// Private API that returns the CGWindowID for an AX window element. The only
/// practical way to identify the same window across AX polls.
@_silgen_name("_AXUIElementGetWindow")
private func _AXUIElementGetWindow(_ element: AXUIElement,
                                   _ windowID: UnsafeMutablePointer<CGWindowID>) -> AXError

@MainActor
final class WindowTracker {
    struct TrackedWindow: Identifiable, Hashable {
        let id: WindowKey
        let pid: pid_t
        let appName: String
        let title: String
        let axFrame: CGRect
        let isMain: Bool
        let isFullscreen: Bool
        /// Visible window count for the owning app at the time of enumeration.
        let appWindowCount: Int
    }

    struct WindowKey: Hashable {
        let pid: pid_t
        let windowID: CGWindowID
    }

    func enumerateWindows() -> [TrackedWindow] {
        var out: [TrackedWindow] = []
        let apps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && !$0.isTerminated && $0.processIdentifier > 0
        }
        for app in apps {
            if app.processIdentifier == ProcessInfo.processInfo.processIdentifier { continue }
            let axApp = AXUIElementCreateApplication(app.processIdentifier)
            var winsValue: CFTypeRef?
            if AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &winsValue) != .success {
                continue
            }
            guard let wins = winsValue as? [AXUIElement] else { continue }

            // Identify the main window for this app (if any), so the manager
            // can drop "extra" windows when the user chooses main-only mode.
            var mainWinID: CGWindowID? = nil
            var mainRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(axApp, kAXMainWindowAttribute as CFString, &mainRef) == .success,
               let mainEl = mainRef as! AXUIElement? {
                var id: CGWindowID = 0
                if _AXUIElementGetWindow(mainEl, &id) == .success { mainWinID = id }
            }

            var visibleForApp: [(WindowKey, pid_t, String, String, CGRect, Bool, Bool)] = []
            for win in wins {
                guard let frame = axFrame(of: win) else { continue }
                if frame.width < 80 || frame.height < 40 { continue }
                if isMinimized(win) { continue }
                guard let cgID = cgWindowID(of: win) else { continue }
                let title = axString(win, kAXTitleAttribute) ?? ""
                let key = WindowKey(pid: app.processIdentifier, windowID: cgID)
                let main = (cgID == mainWinID)
                let fs = isFullscreen(win)
                visibleForApp.append((key, app.processIdentifier, app.localizedName ?? "App", title, frame, main, fs))
            }

            let count = visibleForApp.count
            for tup in visibleForApp {
                out.append(TrackedWindow(id: tup.0, pid: tup.1, appName: tup.2,
                                         title: tup.3, axFrame: tup.4,
                                         isMain: tup.5, isFullscreen: tup.6,
                                         appWindowCount: count))
            }
        }
        return out
    }

    private func axString(_ el: AXUIElement, _ attr: String) -> String? {
        var v: CFTypeRef?
        if AXUIElementCopyAttributeValue(el, attr as CFString, &v) == .success {
            return v as? String
        }
        return nil
    }

    private func isMinimized(_ el: AXUIElement) -> Bool {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXMinimizedAttribute as CFString, &v) == .success
        else { return false }
        return (v as? Bool) ?? false
    }

    private func isFullscreen(_ el: AXUIElement) -> Bool {
        var v: CFTypeRef?
        // kAXFullScreenAttribute is "AXFullScreen" — undocumented but stable
        guard AXUIElementCopyAttributeValue(el, "AXFullScreen" as CFString, &v) == .success
        else { return false }
        return (v as? Bool) ?? false
    }

    private func cgWindowID(of el: AXUIElement) -> CGWindowID? {
        var id: CGWindowID = 0
        return _AXUIElementGetWindow(el, &id) == .success ? id : nil
    }

    private func axFrame(of window: AXUIElement) -> CGRect? {
        var posValue: CFTypeRef?
        var sizeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &posValue) == .success,
              AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeValue) == .success
        else { return nil }

        var pos = CGPoint.zero
        var size = CGSize.zero
        let posVal = posValue as! AXValue
        let sizeVal = sizeValue as! AXValue
        AXValueGetValue(posVal, .cgPoint, &pos)
        AXValueGetValue(sizeVal, .cgSize, &size)
        return CGRect(origin: pos, size: size)
    }
}

extension WindowTracker {
    static func appKitFrame(fromAX axFrame: CGRect) -> CGRect {
        guard let primary = NSScreen.screens.first else { return axFrame }
        let primaryHeight = primary.frame.height
        return CGRect(x: axFrame.minX,
                      y: primaryHeight - axFrame.maxY,
                      width: axFrame.width,
                      height: axFrame.height)
    }
}

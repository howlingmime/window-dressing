import AppKit
import ApplicationServices

/// Private API that returns the CGWindowID for an AX window element. Used by
/// every major macOS window-manager (yabai, Hammerspoon, Rectangle, …) and is
/// the only practical way to identify the same window across AX polls — each
/// `AXUIElementCopyAttributeValue` call returns a freshly-bridged element
/// whose Swift `ObjectIdentifier` is different every time, so we need the
/// underlying CG window number.
@_silgen_name("_AXUIElementGetWindow")
private func _AXUIElementGetWindow(_ element: AXUIElement,
                                   _ windowID: UnsafeMutablePointer<CGWindowID>) -> AXError

/// Enumerates on-screen windows of foreground apps via the Accessibility API.
/// We poll every ~0.5s rather than installing AX observers — observers are
/// finicky across apps that don't fully participate, and polling 0.5s is
/// cheap enough for a window-dressing utility.
@MainActor
final class WindowTracker {
    struct TrackedWindow: Identifiable, Hashable {
        let id: WindowKey
        let pid: pid_t
        let appName: String
        let title: String
        /// Screen-coordinate frame in *AX coordinates* (origin = top-left of primary display).
        let axFrame: CGRect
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
            // Skip ourselves to avoid recursive labels
            if app.processIdentifier == ProcessInfo.processInfo.processIdentifier { continue }
            let axApp = AXUIElementCreateApplication(app.processIdentifier)
            var winsValue: CFTypeRef?
            if AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &winsValue) != .success {
                continue
            }
            guard let wins = winsValue as? [AXUIElement] else { continue }
            for win in wins {
                guard let frame = axFrame(of: win) else { continue }
                // Skip tiny / off-screen / minimized windows
                if frame.width < 80 || frame.height < 40 { continue }
                if isMinimized(win) { continue }
                guard let cgID = cgWindowID(of: win) else { continue }
                let title = axString(win, kAXTitleAttribute) ?? ""
                let key = WindowKey(pid: app.processIdentifier, windowID: cgID)
                out.append(TrackedWindow(id: key,
                                         pid: app.processIdentifier,
                                         appName: app.localizedName ?? "App",
                                         title: title,
                                         axFrame: frame))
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

    private func cgWindowID(of el: AXUIElement) -> CGWindowID? {
        var id: CGWindowID = 0
        let err = _AXUIElementGetWindow(el, &id)
        return err == .success ? id : nil
    }

    private func isMinimized(_ el: AXUIElement) -> Bool {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXMinimizedAttribute as CFString, &v) == .success
        else { return false }
        return (v as? Bool) ?? false
    }

    private func axFrame(of window: AXUIElement) -> CGRect? {
        var posValue: CFTypeRef?
        var sizeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &posValue) == .success,
              AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeValue) == .success
        else { return nil }

        var pos = CGPoint.zero
        var size = CGSize.zero
        // Force-cast to AXValueRef and decode
        let posVal = posValue as! AXValue
        let sizeVal = sizeValue as! AXValue
        AXValueGetValue(posVal, .cgPoint, &pos)
        AXValueGetValue(sizeVal, .cgSize, &size)
        return CGRect(origin: pos, size: size)
    }
}

extension WindowTracker {
    /// AX coordinates use top-left origin on the primary screen.
    /// AppKit window/screen coordinates use bottom-left origin on the primary screen.
    /// This converts an AX frame to AppKit screen coordinates.
    static func appKitFrame(fromAX axFrame: CGRect) -> CGRect {
        guard let primary = NSScreen.screens.first else { return axFrame }
        let primaryHeight = primary.frame.height
        return CGRect(x: axFrame.minX,
                      y: primaryHeight - axFrame.maxY,
                      width: axFrame.width,
                      height: axFrame.height)
    }
}

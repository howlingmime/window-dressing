import ApplicationServices
import AppKit

enum Accessibility {
    static func isTrusted() -> Bool {
        AXIsProcessTrusted()
    }

    /// Triggers the system prompt the first time and opens the prefs pane.
    static func requestAndOpenPrefs() {
        // `kAXTrustedCheckOptionPrompt` is the CFString "AXTrustedCheckOptionPrompt".
        // Constructing the dict with the literal avoids touching the Swift-imported
        // global which the strict-concurrency checker flags as non-Sendable.
        let opts: NSDictionary = ["AXTrustedCheckOptionPrompt": true]
        _ = AXIsProcessTrustedWithOptions(opts)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}

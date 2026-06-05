import SwiftUI
import AppKit

@main
struct WindowDressingApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // No SwiftUI scenes — the app is purely a menu-bar agent and
        // borderless floating panels. Settings are presented through a
        // dedicated NSWindow owned by AppDelegate. We still need *some*
        // Scene declaration for SwiftUI's `App` requirement, so use an
        // empty Settings scene that we never show.
        Settings { EmptyView() }
    }
}

import SwiftUI

@main
struct CaptivePortalAgentApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        // No windows: everything goes through the menu bar item
        Settings { EmptyView() }
    }
}

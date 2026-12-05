import SwiftUI

@main
struct CaptivePortalAgentApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        // Geen vensters — alles via de statusbalk
        Settings { EmptyView() }
    }
}

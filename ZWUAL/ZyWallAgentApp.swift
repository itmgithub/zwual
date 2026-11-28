import SwiftUI

@main
struct ZyWallAgentApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        // Geen vensters — alles via de statusbalk
        Settings { EmptyView() }
    }
}

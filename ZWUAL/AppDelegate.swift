import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let captivePortalService = CaptivePortalService()
    private var statusBarController: StatusBarController?

    /// Maximum time quitting waits for the firewall to confirm the logout.
    private let logoutTimeoutOnQuit: TimeInterval = 3

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        statusBarController = StatusBarController(service: captivePortalService)
    }

    /// Delays quitting until the logout request has been sent, so the firewall
    /// session really ends instead of lingering until its own timeout.
    /// Covers every way of quitting: the menu, ⌘Q, system logout and shutdown.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard captivePortalService.hasActiveSession else { return .terminateNow }

        var replied = false
        let finish = {
            guard !replied else { return }
            replied = true
            sender.reply(toApplicationShouldTerminate: true)
        }

        let logout = captivePortalService.logout(timeout: logoutTimeoutOnQuit)
        Task { @MainActor in
            await logout.value
            finish()
        }
        // Hard upper bound: never let a hanging request block quitting.
        DispatchQueue.main.asyncAfter(deadline: .now() + logoutTimeoutOnQuit + 1, execute: finish)
        return .terminateLater
    }
}

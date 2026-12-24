import AppKit
import SwiftUI
import Combine

final class StatusBarController: NSObject {
    private var statusItem: NSStatusItem
    private let service: CaptivePortalService
    private var cancellables = Set<AnyCancellable>()
    private var preferencesWindow: NSWindow?
    private var aboutWindow: NSWindow?

    init(service: CaptivePortalService) {
        self.service = service
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()
        setupButton()
        observeState()
    }

    // MARK: - Setup

    private func setupButton() {
        guard let button = statusItem.button else { return }
        button.action = #selector(handleClick(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.target = self
        applyIcon(for: .disconnected)
    }

    private func observeState() {
        service.$state
            .receive(on: RunLoop.main)
            .sink { [weak self] state in self?.applyIcon(for: state) }
            .store(in: &cancellables)

        // Login failed on an untrusted certificate: open Settings so it can be reviewed/accepted
        service.$untrustedCertificate
            .receive(on: RunLoop.main)
            .compactMap { $0 }
            .sink { [weak self] _ in self?.showPreferences() }
            .store(in: &cancellables)

        // Firewall rejected the login (e.g. wrong password): open Settings to show why
        service.$loginError
            .receive(on: RunLoop.main)
            .compactMap { $0 }
            .sink { [weak self] _ in self?.showPreferences() }
            .store(in: &cancellables)
    }

    // MARK: - Click handling

    @objc private func handleClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else { return }
        if event.type == .rightMouseUp {
            showContextMenu()
        } else {
            handleLeftClick()
        }
    }

    private func handleLeftClick() {
        switch service.state {
        case .disconnected, .failed:
            if !service.isConfigured {
                showPreferences()
            } else {
                service.login()
            }
        case .connecting, .connected:
            service.logout()
        }
    }

    // MARK: - Context menu (right click)

    private func showContextMenu() {
        let menu = NSMenu()

        let prefsItem = NSMenuItem(title: String(localized: "Settings…"), action: #selector(showPreferences), keyEquivalent: ",")
        prefsItem.target = self
        menu.addItem(prefsItem)

        let aboutItem = NSMenuItem(title: String(localized: "About ZWUAL"), action: #selector(showAbout), keyEquivalent: "")
        aboutItem.target = self
        menu.addItem(aboutItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: String(localized: "Quit ZWUAL"), action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        menu.appearance = AppTheme.load().appearance

        // Attach the menu only for this click: with a menu attached, the status item
        // would show it on every click and left clicks could no longer log in.
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func quitApp() {
        // Logout happens in AppDelegate.applicationShouldTerminate
        NSApp.terminate(nil)
    }

    // MARK: - Windows

    @objc private func showPreferences() {
        if preferencesWindow == nil {
            let root = PreferencesView(onClose: { [weak self] in self?.preferencesWindow?.close() },
                                       onThemeChange: { [weak self] in self?.apply($0) })
                .environmentObject(service)
            preferencesWindow = makePanel(title: String(localized: "ZWUAL — Settings"), rootView: root)
        }
        present(preferencesWindow)
    }

    @objc private func showAbout() {
        if aboutWindow == nil {
            let root = AboutView(onClose: { [weak self] in self?.aboutWindow?.close() })
            aboutWindow = makePanel(title: String(localized: "About ZWUAL"), rootView: root)
        }
        present(aboutWindow)
    }

    /// Also used by the screenshot tool (Tools/screenshots).
    func makePanel<V: View>(title: String, rootView: V) -> NSPanel {
        let hosting = NSHostingView(rootView: rootView)
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: hosting.fittingSize),
            styleMask: [.titled, .closable, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.title = title
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.appearance = AppTheme.load().appearance
        panel.contentView = hosting
        return panel
    }

    private func apply(_ theme: AppTheme) {
        for window in [preferencesWindow, aboutWindow] { window?.appearance = theme.appearance }
    }

    private func present(_ window: NSWindow?) {
        // Deferred to the next run-loop cycle: avoids a SwiftUI/AppKit layout-recursion warning
        DispatchQueue.main.async {
            window?.center()
            window?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    // MARK: - Icon

    private func applyIcon(for state: ConnectionState) {
        guard let button = statusItem.button else { return }
        let base = FirewallIcon.makeImage()
        switch state {
        case .disconnected:
            button.image = base               // template: the system draws it white or black
        case .connecting:
            button.image = FirewallIcon.tinted(base, color: .systemOrange)
        case .connected:
            button.image = FirewallIcon.tinted(base, color: .systemRed)
        case .failed:
            button.image = FirewallIcon.tinted(base, color: .systemGray)
        }
    }
}

// MARK: - NSWindowDelegate

extension StatusBarController: NSWindowDelegate {
    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if window === preferencesWindow { preferencesWindow = nil }
        if window === aboutWindow { aboutWindow = nil }
    }
}

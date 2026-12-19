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
            let root = PreferencesView(onClose: { [weak self] in self?.preferencesWindow?.close() })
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

    private func makePanel<V: View>(title: String, rootView: V) -> NSPanel {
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
        panel.contentView = hosting
        return panel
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
        let base = makeFirewallIcon()
        switch state {
        case .disconnected:
            button.image = base               // template: the system draws it white or black
        case .connecting:
            button.image = tinted(base, color: .systemOrange)
        case .connected:
            button.image = tinted(base, color: .systemRed)
        case .failed:
            button.image = tinted(base, color: .systemGray)
        }
    }

    /// Draws the usual network-diagram symbol for a firewall: a triangle pointing
    /// right with a vertical bar at its tip, inside a circle, like a diode symbol.
    /// Drawn in code, not taken from the asset catalog, so it can be a template image.
    private func makeFirewallIcon() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { _ in
            let cx: CGFloat = 9, cy: CGFloat = 9
            let r:  CGFloat = 7.5   // circle radius
            let lw: CGFloat = 1.4   // line width

            NSColor.black.set()

            // Circle (outline only)
            let circle = NSBezierPath(ovalIn: NSRect(x: cx - r, y: cy - r,
                                                     width: r * 2, height: r * 2))
            circle.lineWidth = lw
            circle.stroke()

            // Triangle pointing right
            // Base (left): x = cx - r*0.38, top/bottom: cy ± r*0.55
            // Tip (right): x = cx + r*0.32
            let bx: CGFloat = cx - r * 0.38   // base x
            let px: CGFloat = cx + r * 0.32   // tip x
            let hh: CGFloat = r * 0.55        // half height

            let tri = NSBezierPath()
            tri.move(to: NSPoint(x: bx, y: cy + hh))   // top left
            tri.line(to: NSPoint(x: bx, y: cy - hh))   // bottom left
            tri.line(to: NSPoint(x: px, y: cy))        // tip, right
            tri.close()
            tri.fill()

            // Vertical bar at the tip (right side, like a diode's cathode)
            let lx = px + 1.5
            let bar = NSBezierPath()
            bar.move(to: NSPoint(x: lx, y: cy + hh))
            bar.line(to: NSPoint(x: lx, y: cy - hh))
            bar.lineWidth = lw + 0.2
            bar.stroke()

            return true
        }
        image.isTemplate = true
        return image
    }

    private func tinted(_ source: NSImage, color: NSColor) -> NSImage {
        guard let copy = source.copy() as? NSImage else { return source }
        copy.isTemplate = false
        copy.lockFocus()
        color.set()
        NSRect(origin: .zero, size: copy.size).fill(using: .sourceAtop)
        copy.unlockFocus()
        return copy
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

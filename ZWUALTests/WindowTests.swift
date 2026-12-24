import SwiftUI
import XCTest

/// The windows as the status bar controller opens them, operated through accessibility.
@MainActor
final class WindowTests: ZWUALTestCase {
    /// SwiftUI only builds its accessibility tree when an assistive app asks for it.
    override func setUp() async throws {
        try await super.setUp()
        NSApplication.shared.setValue(true, forKey: "accessibilityEnhancedUserInterface")
    }

    /// SwiftUI's nodes have the accessibility methods, but do not declare the protocol.
    private func element(_ label: String, in root: Any) -> NSObject? {
        guard let node = root as? NSObject,
              node.responds(to: #selector(NSAccessibilityProtocol.accessibilityChildren)) else { return nil }
        for key in ["accessibilityLabel", "accessibilityTitle"] where node.value(forKey: key) as? String == label {
            return node
        }
        for child in node.value(forKey: "accessibilityChildren") as? [Any] ?? [] {
            if let found = element(label, in: child) { return found }
        }
        return nil
    }

    private func press(_ label: String, in window: NSWindow, line: UInt = #line) async {
        guard let view = window.contentView else { return XCTFail("no view", line: line) }
        await waitUntil("element \(label)", line: line) { element(label, in: view) != nil }
        _ = element(label, in: view)?.perform(#selector(NSAccessibilityProtocol.accessibilityPerformPress))
        try? await Task.sleep(for: .milliseconds(100))
    }

    private func window(_ view: some View) -> NSWindow {
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 560, height: 400), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        window.layoutIfNeeded()
        return window
    }

    private func open(_ action: String, _ controller: StatusBarController, title: String) async throws -> NSWindow {
        controller.perform(Selector((action)))
        await waitUntil(title) { NSApplication.shared.windows.contains { $0.title == title && $0.isVisible } }
        return try XCTUnwrap(NSApplication.shared.windows.first { $0.title == title && $0.isVisible })
    }

    func testControllerOpensWindowsWithTheChosenTheme() async throws {
        AppTheme.dark.save()
        let controller = StatusBarController(service: makeService())
        for (action, title) in [("showPreferences", "ZWUAL — Settings"), ("showAbout", "About ZWUAL")] {
            let window = try await open(action, controller, title: title)
            XCTAssertEqual(window.appearance?.name, .darkAqua)
            window.close()
            XCTAssertFalse(window.isVisible)
        }
    }

    func testRejectedLoginOpensSettings() async throws {
        let service = makeService()
        let controller = StatusBarController(service: service)
        await service.loginRejected("wrong password", attempt: 0)
        await waitUntil("settings") { NSApplication.shared.windows.contains { $0.title == "ZWUAL — Settings" && $0.isVisible } }
        NSApplication.shared.windows.first { $0.title == "ZWUAL — Settings" && $0.isVisible }?.close()
        withExtendedLifetime(controller) {}
    }

    func testIconIsATemplateOnlyWhenNotTinted() {
        let icon = FirewallIcon.makeImage()
        XCTAssertTrue(icon.isTemplate)
        XCTAssertFalse(FirewallIcon.tinted(icon, color: .systemRed).isTemplate)
    }

    func testSaveStoresTheFormAndClearsTheOldError() async throws {
        try configure()
        let service = makeService()
        await service.loginRejected("wrong password", attempt: 0)
        var closed = false
        let window = window(PreferencesView(onClose: { closed = true }).environmentObject(service))
        await press("Save", in: window)
        XCTAssertNil(service.loginError)
        XCTAssertEqual(UserDefaults.standard.string(forKey: DefaultsKey.username), "alice")
        await waitUntil("closed") { closed }
    }

    func testSaveRefusesALoginBodyWithoutPassword() async throws {
        var profile = PortalProfile()
        profile.loginBody = "user={username}"
        try configure(profile: profile)
        let service = makeService()
        await service.loginRejected("old", attempt: 0)
        await press("Save", in: window(PreferencesView().environmentObject(service)))
        XCTAssertEqual(service.loginError, "old", "nothing was saved")
    }

    func testAcceptAndForgetCertificate() async throws {
        try configure()
        let service = makeService()
        await service.certificateRejected(CertificateInfo(host: "fw.test", subject: "fw", fingerprint: "AA"), attempt: 0)
        let window = window(PreferencesView().environmentObject(service))
        await press("Accept certificate", in: window)
        XCTAssertEqual(CertificateTrustStore.acceptedFingerprint(forHost: "fw.test"), "AA")
        await press("Forget", in: window)
        XCTAssertNil(CertificateTrustStore.acceptedFingerprint(forHost: "fw.test"))
    }

    func testPortalTabRestoresDefaults() async throws {
        UserDefaults.standard.set(true, forKey: DefaultsKey.showPortalSettings)
        var draft = PortalDraft(.default)
        draft.loginPath = "other.cgi"
        let binding = Binding(get: { draft }, set: { draft = $0 })
        await press("Restore defaults", in: window(PortalSettingsTab(portal: binding, notice: .constant(nil))))
        XCTAssertTrue(draft.profile.isDefault)
    }

    func testKeychainErrorIsShownAndNothingIsSaved() async throws {
        try configure()
        keychain.failure = errSecInteractionNotAllowed
        var closed = false
        let form = PreferencesView(onClose: { closed = true }, password: "new").environmentObject(makeService())
        UserDefaults.standard.set("before", forKey: DefaultsKey.username)
        await press("Save", in: window(form))
        try await Task.sleep(for: .seconds(1))
        XCTAssertFalse(closed, "the form stays open")
        XCTAssertEqual(UserDefaults.standard.string(forKey: DefaultsKey.username), "before")
        XCTAssertEqual(KeychainHelper.password(forKey: KeychainKey.password), "p&ss")
    }

    func testEverySettingsTabShowsItsContent() async throws {
        UserDefaults.standard.set(true, forKey: DefaultsKey.showPortalSettings)
        for (tab, label) in [(PreferencesView.Tab.account, "Check certificate"), (.general, "Theme:"), (.portal, "Copy profile")] {
            let view = try XCTUnwrap(window(PreferencesView(tab: tab).environmentObject(makeService())).contentView)
            await waitUntil("\(tab)") { element(label, in: view) != nil }
        }
    }

    func testAboutOpensTheLicense() async throws {
        let window = window(AboutView())
        window.orderFront(nil)
        defer { window.close() }
        await press("BSD 3-Clause License", in: window)
        await press("Close", in: window)
    }
}

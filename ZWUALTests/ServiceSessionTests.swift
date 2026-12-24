import XCTest

@MainActor
final class ServiceSessionTests: ZWUALTestCase {
    private func connected(keepAlive: TimeInterval = 30) async throws -> CaptivePortalService {
        let service = makeService(keepAlive: keepAlive)
        service.login()
        await waitUntil("connected") { service.state == .connected }
        return service
    }

    private func setCookie(_ value: String) {
        let properties: [HTTPCookiePropertyKey: Any] = [.name: "sid", .value: value, .domain: "fw.test", .path: "/"]
        HTTPCookieStorage.shared.setCookie(HTTPCookie(properties: properties)!)
    }

    private var storedCookies: [String] { HTTPCookieStorage.shared.cookies?.map(\.value) ?? [] }

    func testLogoutTakesTheCookiesAlongAndClearsThem() async throws {
        try configure()
        let service = try await connected()
        setCookie("old")
        let task = service.logout()
        XCTAssertEqual(service.state, .disconnected, "the icon changes at once")
        XCTAssertEqual(storedCookies, [])
        await task.value
        let request = try XCTUnwrap(MockFirewall.requests(to: "setuser.cgi").first)
        XCTAssertEqual(request.request.value(forHTTPHeaderField: "Cookie"), "sid=old")
        XCTAssertEqual(request.body, "perform=logout&mp_idx=0")
    }

    func testLateLogoutLeavesTheCookiesOfANewLogin() async throws {
        try configure()
        MockFirewall.answer = { request in
            request.url?.lastPathComponent == "setuser.cgi" ? .init(delay: 0.4) : .init()
        }
        let service = try await connected()
        let logout = service.logout()
        service.login()
        setCookie("new")
        await logout.value
        XCTAssertEqual(storedCookies, ["new"])
        await waitUntil("connected again") { service.state == .connected }
    }

    func testFailedLogoutIsShown() async throws {
        var profile = PortalProfile()
        profile.logoutFailure = ["still here"]
        try configure(profile: profile)
        let service = try await connected()
        MockFirewall.answer = { _ in .init(body: "still here") }
        await service.logout().value
        XCTAssertEqual(service.state, .failed)
        XCTAssertNotNil(service.lastError)
    }

    func testKeepAliveDetectsAnExpiredSession() async throws {
        try configure()
        let service = try await connected(keepAlive: 0.05)
        await waitUntil("two keepalives") { MockFirewall.requests(to: "access.cgi").count >= 2 }
        XCTAssertEqual(service.state, .connected)
        MockFirewall.answer = { _ in .init(status: 401) }
        await waitUntil("expired") { service.state == .disconnected }
        XCTAssertTrue(service.lastError?.contains("expired") == true)
    }

    func testKeepAliveIgnoresNetworkErrors() async throws {
        try configure()
        let service = try await connected(keepAlive: 0.05)
        MockFirewall.answer = { _ in .init(error: .networkConnectionLost) }
        let before = MockFirewall.requests(to: "access.cgi").count
        await waitUntil("more keepalives") { MockFirewall.requests(to: "access.cgi").count > before + 2 }
        XCTAssertEqual(service.state, .connected)
    }

    func testForgetLogsOutOfThatFirewallOnly() async throws {
        try configure()
        CertificateTrustStore.accept(CertificateInfo(host: "fw.test", subject: "fw", fingerprint: "AA"))
        let service = try await connected()
        service.forgetCertificate(host: "other.test")
        XCTAssertEqual(service.state, .connected)
        service.forgetCertificate(host: "FW.test")
        XCTAssertNil(CertificateTrustStore.acceptedFingerprint(forHost: "fw.test"), "effective at once")
        XCTAssertEqual(service.state, .disconnected)
        await waitUntil("logout sent") { MockFirewall.requests(to: "setuser.cgi").count == 1 }
    }

    func testQuitWithoutASessionIsImmediate() {
        XCTAssertEqual(AppDelegate().applicationShouldTerminate(NSApplication.shared), .terminateNow)
    }
}

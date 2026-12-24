import XCTest

@MainActor
final class ServiceLoginTests: ZWUALTestCase {
    func testLoginSendsCredentialsAndConnects() async throws {
        try configure()
        MockFirewall.answer = { request in
            request.url?.lastPathComponent == "start"
                ? .init(status: 302, redirect: "/login.html?gw_addr=https://10.0.0.1&mp_idx=7") : .init()
        }
        let service = makeService()
        XCTAssertTrue(service.isConfigured)
        service.login()
        XCTAssertEqual(service.state, .connecting)
        await waitUntil("connected") { service.state == .connected }
        let post = try XCTUnwrap(MockFirewall.requests(to: "weblogin.cgi").first)
        XCTAssertEqual(post.request.url?.absoluteString, "https://10.0.0.1/weblogin.cgi")
        XCTAssertEqual(post.body, "username=alice&password=p%26ss&mp_idx=7")
        XCTAssertEqual(service.activeHost, "10.0.0.1")
    }

    func testIncompleteConfiguration() async {
        let service = makeService()
        XCTAssertFalse(service.isConfigured)
        service.login()
        await waitUntil("failed") { service.state == .failed }
        XCTAssertEqual(service.lastError, "Configuration incomplete")
        XCTAssertTrue(MockFirewall.requests.isEmpty)
    }

    func testRejectedLoginShowsTheReason() async throws {
        try configure()
        MockFirewall.answer = { _ in .init(body: "login failed") }
        let service = makeService()
        service.login()
        await waitUntil("rejected") { service.loginError != nil }
        XCTAssertEqual(service.state, .disconnected)
        XCTAssertFalse(service.hasActiveSession)
        service.clearLoginError()
        XCTAssertNil(service.loginError)
    }

    func testPasswordIsNotSentToHTTPFromAnHTTPSPage() async throws {
        try configure()
        MockFirewall.answer = { request in
            request.url?.lastPathComponent == "start"
                ? .init(status: 302, redirect: "/login.html?gw_addr=http://fw.test") : .init()
        }
        let service = makeService()
        service.login()
        await waitUntil("refused") { service.loginError != nil }
        XCTAssertEqual(service.loginError, CaptivePortalService.downgradeMessage)
        XCTAssertTrue(MockFirewall.requests(to: "weblogin.cgi").isEmpty, "nothing may be sent")
        XCTAssertFalse(service.hasActiveSession)
    }

    func testPlainHTTPStillWorksWhenTheUserConfiguredIt() async throws {
        try configure(url: "http://fw.test/start")
        let service = makeService()
        service.login()
        await waitUntil("connected") { service.state == .connected }
    }

    func testInvalidPortalURL() async throws {
        var profile = PortalProfile()
        profile.keepAlivePath = ""
        try configure(profile: profile)
        let service = makeService()
        service.login()
        await waitUntil("failed") { service.state == .failed }
        XCTAssertEqual(service.lastError, "The portal URLs in Settings are not valid")
    }

    func testNetworkErrorsHaveReadableMessages() async throws {
        try configure()
        let expected: [(URLError.Code, String)] = [
            (.notConnectedToInternet, "Cannot reach"), (.cannotFindHost, "Host name not found"),
            (.timedOut, "timed out"), (.secureConnectionFailed, "TLS error"),
            (.cannotConnectToHost, "Connection refused"), (.badServerResponse, "error code"),
        ]
        for (code, text) in expected {
            MockFirewall.answer = { _ in .init(error: code) }
            let service = makeService()
            service.login()
            await waitUntil("failed") { service.state == .failed }
            XCTAssertTrue(service.lastError?.contains(text) == true, service.lastError ?? "nil")
        }
    }

    func testLogoutDuringLoginWins() async throws {
        try configure()
        MockFirewall.answer = { request in
            request.url?.lastPathComponent == "weblogin.cgi" ? .init(delay: 0.3) : .init()
        }
        let service = makeService()
        service.login()
        await waitUntil("login sent") { !MockFirewall.requests(to: "weblogin.cgi").isEmpty }
        await service.logout().value
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(service.state, .disconnected)
    }
}

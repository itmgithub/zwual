import XCTest

final class VerdictTests: XCTestCase {
    private typealias Service = CaptivePortalService
    private let form = #"<form name="login"><input type="password"></form>"#
    private let keepAlive = URL(string: "https://fw.test/access.cgi?callback=getTimes")!

    private func answer(_ status: Int = 200, _ body: String = "", page: String = "weblogin.cgi") -> ProbedResponse {
        ProbedResponse(finalURL: URL(string: "https://fw.test/\(page)"), statusCode: status, body: body)
    }

    private func login(_ response: ProbedResponse, _ change: (inout PortalProfile) -> Void = { _ in }) -> Service.LoginOutcome {
        var profile = PortalProfile()
        change(&profile)
        return Service.evaluateLogin(response, profile: profile)
    }

    private func assertRejected(_ outcome: Service.LoginOutcome, _ text: String, line: UInt = #line) {
        guard case .rejected(let message) = outcome else { return XCTFail("not rejected", line: line) }
        XCTAssertTrue(message.contains(text), message, line: line)
    }

    func testBuiltInLoginDetection() {
        XCTAssertEqual(login(answer(200, "Welcome")), .success)
        XCTAssertEqual(login(answer(page: "ok.html?error_num=0")), .success)
        assertRejected(login(answer(page: "x?error_num=-2")), "locked out")
        assertRejected(login(answer(200, "location='e.html?error_num=-5'")), "expired")
        assertRejected(login(answer(200, form)), "check username")
        assertRejected(login(answer(200, form + #"<p class="a redfont">Login denied</p>"#)), "denied")
        assertRejected(login(answer(200, form + #"<p class="redfont">Too &amp; many</p>"#)), "Too & many")
        assertRejected(login(answer(page: "login.html")), "check username")
        assertRejected(login(answer(500)), "HTTP 500")
        assertRejected(login(answer(200, "Authentication FAILED")), "authentication failed")
    }

    func testEveryErrorNumberHasItsOwnMessage() {
        let messages = (1...11).map { Service.message(forErrorNum: "-\($0)") }
        XCTAssertEqual(Set(messages).count, 11)
        XCTAssertTrue(messages[10].contains("-11"), "an unknown code is shown")
    }

    func testLoginRulesComeBeforeTheBuiltInDetection() {
        XCTAssertEqual(login(answer(200, form + "Hi")) { $0.loginSuccess = ["Hi"] }, .success)
        assertRejected(login(answer(200, "Hi no")) { $0.loginSuccess = ["Hi"]; $0.loginFailure = ["no"] }, "no")
        assertRejected(login(answer(200, "x")) { $0.loginSuccess = ["Hi"] }, "none of the success rules")
        assertRejected(login(answer(page: "x?error_num=-1")) { $0.loginSuccess = ["Hi"] }, "Incorrect")
        assertRejected(login(answer(500, "bad")) { $0.loginFailure = ["bad"] }, "HTTP 500")
        XCTAssertEqual(login(answer(200, "x")) { $0.loginSuccess = ["status:1"] }, .success, "invalid rules do not count")
    }

    func testSessionExpired() {
        func expired(_ response: ProbedResponse, _ change: (inout PortalProfile) -> Void = { _ in }) -> Bool {
            var profile = PortalProfile()
            change(&profile)
            return Service.isSessionExpired(response, keepAliveURL: keepAlive, profile: profile)
        }
        XCTAssertFalse(expired(answer(200, "getTimes(100)", page: "access.cgi")))
        XCTAssertTrue(expired(answer(401, page: "access.cgi")))
        XCTAssertTrue(expired(answer(200, #"getTimes("-1")"#, page: "access.cgi")))
        XCTAssertTrue(expired(answer(page: "redirect.cgi")))
        XCTAssertTrue(expired(answer(200, form, page: "access.cgi")))
        XCTAssertFalse(expired(answer(200, "alive", page: "redirect.cgi")) { $0.sessionActive = ["alive"] })
        XCTAssertTrue(expired(answer(200, "x", page: "access.cgi")) { $0.sessionActive = ["alive"] })
    }

    func testLogout() {
        func logout(_ success: [String], _ failure: [String]) -> Service.LogoutOutcome {
            var profile = PortalProfile()
            profile.logoutSuccess = success
            profile.logoutFailure = failure
            return Service.evaluateLogout(answer(200, "bye"), profile: profile)
        }
        XCTAssertEqual(logout([], []), .unknown)
        XCTAssertEqual(logout(["bye"], []), .success)
        guard case .failed = logout(["bye"], ["bye"]) else { return XCTFail("failure rules win") }
        guard case .failed = logout(["other"], []) else { return XCTFail("no success rule matches") }
    }

    func testGatewayAndIndexFromTheLoginPage() {
        let login = URL(string: "https://fw.test:8443/user/login.html?a=1#x")!
        func response(_ url: String) -> URLResponse {
            URLResponse(url: URL(string: url)!, mimeType: nil, expectedContentLength: 0, textEncodingName: nil)
        }
        let redirected = response("https://fw.test/login.html?gw_addr=https://10.0.0.1&mp_idx=2")
        XCTAssertEqual(Service.extractGwAddr(from: redirected, fallback: login).absoluteString, "https://10.0.0.1")
        XCTAssertEqual(Service.extractQueryParam("mp_idx", from: redirected), "2")
        XCTAssertEqual(Service.extractGwAddr(from: response("https://fw.test/"), fallback: login).absoluteString,
                       "https://fw.test:8443")
    }

    func testDowngradeToHTTP() {
        func downgrade(_ login: String, _ post: String, path: String = "weblogin.cgi") -> Bool {
            var profile = PortalProfile()
            profile.loginPath = path
            return Service.isDowngrade(loginURL: URL(string: login)!, postURL: URL(string: post)!, profile: profile)
        }
        XCTAssertTrue(downgrade("https://fw.test", "http://fw.test/weblogin.cgi"))
        XCTAssertTrue(downgrade("HTTPS://fw.test", "ftp://fw.test/weblogin.cgi"))
        XCTAssertFalse(downgrade("https://fw.test", "https://other.test/weblogin.cgi"))
        XCTAssertFalse(downgrade("http://fw.test", "http://fw.test/weblogin.cgi"))
        XCTAssertFalse(downgrade("https://fw.test", "http://fw.test/in", path: "http://fw.test/in"), "the user's own choice")
    }
}

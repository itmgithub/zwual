import XCTest

final class RuleAndProfileTests: XCTestCase {
    private let gateway = URL(string: "https://fw.test")!

    private func answer(_ status: Int = 200, _ body: String = "", url: String = "https://fw.test/x") -> ProbedResponse {
        ProbedResponse(finalURL: URL(string: url), statusCode: status, body: body)
    }

    func testRulesMatchStatusURLAndText() {
        XCTAssertTrue(ResponseRule("status:401")!.matches(answer(401)))
        XCTAssertFalse(ResponseRule("status:401")!.matches(answer(403)))
        XCTAssertTrue(ResponseRule("STATUS: 4XX")!.matches(answer(499)))
        XCTAssertFalse(ResponseRule("status:4xx")!.matches(answer(500)))
        XCTAssertTrue(ResponseRule("url:REDIRECT.cgi")!.matches(answer(url: "https://fw.test/redirect.cgi")))
        XCTAssertFalse(ResponseRule("url:redirect")!.matches(ProbedResponse(finalURL: nil, statusCode: 200, body: "")))
        XCTAssertTrue(ResponseRule("text:Login denied")!.matches(answer(200, "<p>LOGIN DENIED</p>")))
        XCTAssertTrue(ResponseRule("note: x")!.matches(answer(200, "note: x")), "an unknown prefix is text")
    }

    func testInvalidRulesAreRejected() {
        for raw in ["", "  ", "# comment", "status:", "status:40", "status:xxx", "status:abc", "url:", "text: "] {
            XCTAssertNil(ResponseRule(raw), raw)
        }
        var profile = PortalProfile()
        profile.logoutFailure = ["status:9", "fine"]
        XCTAssertEqual(profile.invalidRules, ["status:9"])
    }

    func testRuleDescription() {
        XCTAssertEqual(ResponseRule("text:a")?.description, "a")
        XCTAssertEqual(ResponseRule("status:4XX")?.description, "status:4xx")
    }

    func testURLsResolveAgainstTheGateway() {
        func resolve(_ path: String, _ base: String = "https://fw.test") -> String? {
            PortalProfile.resolve(path, gwAddr: URL(string: base)!, mpIdx: "a&b")?.absoluteString
        }
        XCTAssertEqual(resolve("weblogin.cgi"), "https://fw.test/weblogin.cgi")
        XCTAssertEqual(resolve(" /weblogin.cgi "), "https://fw.test/weblogin.cgi")
        XCTAssertEqual(resolve("x.cgi", "https://fw.test:8443/portal"), "https://fw.test:8443/portal/x.cgi")
        XCTAssertEqual(resolve("x?i={mp_idx}"), "https://fw.test/x?i=a%26b")
        XCTAssertEqual(resolve("http://other.test/y"), "http://other.test/y")
        XCTAssertNil(resolve("  "))
    }

    func testBodiesAreFormEncodedInOnePass() {
        let body = PortalProfile.default.loginBody(username: "é+&=", password: "{mp_idx}", mpIdx: "3")
        XCTAssertEqual(body, "username=%C3%A9%2B%26%3D&password=%7Bmp_idx%7D&mp_idx=3")
        XCTAssertEqual(PortalProfile.default.logoutBody(mpIdx: "3"), "perform=logout&mp_idx=3")
        XCTAssertEqual(PortalProfile.fill("{unknown}{open", ["open": "x"]), "{unknown}{open")
        XCTAssertTrue(PortalProfile.default.loginBodyHasPassword)
    }

    func testJSONKeepsDefaultsForMissingKeys() throws {
        let profile = try PortalProfile.fromJSON(#"{"loginPath":"in.cgi","loginFailure":[]}"#)
        XCTAssertEqual(profile.loginPath, "in.cgi")
        XCTAssertEqual(profile.loginFailure, [], "an empty list means no rules")
        XCTAssertEqual(profile.sessionExpired, PortalProfile.default.sessionExpired)
        XCTAssertEqual(try PortalProfile.fromJSON(profile.json), profile)
        XCTAssertThrowsError(try PortalProfile.fromJSON("no json"))
    }

    func testStorageRoundTripAndDamagedData() throws {
        let name = "ZWUALTests.profile"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        var profile = PortalProfile()
        profile.logoutPath = "bye.cgi"
        profile.save(to: defaults)
        XCTAssertEqual(PortalProfile.load(from: defaults), profile)
        defaults.set(Data("damaged".utf8), forKey: DefaultsKey.portalProfile)
        XCTAssertEqual(PortalProfile.load(from: defaults), .default)
        PortalProfile.default.save(to: defaults)
        XCTAssertNil(defaults.object(forKey: DefaultsKey.portalProfile), "the default is not stored")
    }

    func testDraftRoundTripAndComments() {
        XCTAssertEqual(PortalDraft(.default).profile, .default)
        var draft = PortalDraft(.default)
        draft.loginPath = " in.cgi "
        draft.loginSuccess = "one\n\n# comment\n two "
        XCTAssertEqual(draft.profile.loginPath, "in.cgi")
        XCTAssertEqual(draft.profile.loginSuccess, ["one", "two"])
    }
}

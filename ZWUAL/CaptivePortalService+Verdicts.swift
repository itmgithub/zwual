import Foundation

// MARK: - Verdicts (the profile's rules first, then the built-in detection)

extension CaptivePortalService {
    enum LoginOutcome: Equatable {
        case success
        case rejected(String)
    }

    enum LogoutOutcome: Equatable {
        case success
        case failed(String)
        /// No logout rules configured, or none decided. The firmware gives no
        /// reliable built-in signal, so this is treated as success.
        case unknown
    }

    /// Login verdict. A failure rule that matches → rejected. A success rule that
    /// matches → success, even when the built-in detection would say no. Success rules
    /// configured but none matches → rejected. No rules decide → built-in detection.
    /// When rejecting, the built-in message is used if it has one (e.g. from `error_num`).
    static func evaluateLogin(_ response: ProbedResponse, profile: PortalProfile) -> LoginOutcome {
        let builtIn = evaluateLoginResponse(finalURL: response.finalURL, statusCode: response.statusCode, html: response.body)
        if let rule = ResponseRule.firstMatch(in: profile.loginFailure, for: response) {
            if case .rejected = builtIn { return builtIn }
            return .rejected(String(localized: "Login failed: the answer matches the failure rule “\(rule.description)”."))
        }
        if ResponseRule.firstMatch(in: profile.loginSuccess, for: response) != nil { return .success }
        if profile.loginSuccess.contains(where: { ResponseRule($0) != nil }) {
            if case .rejected = builtIn { return builtIn }
            return .rejected(String(localized: "Login failed: the answer matches none of the success rules."))
        }
        return builtIn
    }

    /// Keepalive verdict, same order as `evaluateLogin`: expired rules, then active
    /// rules (configured but none matches → expired), then the built-in detection.
    static func isSessionExpired(_ response: ProbedResponse, keepAliveURL: URL, profile: PortalProfile) -> Bool {
        if ResponseRule.firstMatch(in: profile.sessionExpired, for: response) != nil { return true }
        if ResponseRule.firstMatch(in: profile.sessionActive, for: response) != nil { return false }
        if profile.sessionActive.contains(where: { ResponseRule($0) != nil }) { return true }
        return isSessionExpired(statusCode: response.statusCode, body: response.body, finalURL: response.finalURL,
                                expectedPage: keepAliveURL.lastPathComponent)
    }

    /// Logout verdict: failure rules, then success rules (configured but none
    /// matches → failed), otherwise unknown.
    static func evaluateLogout(_ response: ProbedResponse, profile: PortalProfile) -> LogoutOutcome {
        if let rule = ResponseRule.firstMatch(in: profile.logoutFailure, for: response) {
            return .failed(String(localized: "The firewall did not confirm the logout (failure rule “\(rule.description)” matched)."))
        }
        if ResponseRule.firstMatch(in: profile.logoutSuccess, for: response) != nil { return .success }
        if profile.logoutSuccess.contains(where: { ResponseRule($0) != nil }) {
            return .failed(String(localized: "The firewall did not confirm the logout (no success rule matched)."))
        }
        return .unknown
    }

    // MARK: - Built-in detection

    /// The keepalive answer means the session is gone:
    /// - the request was redirected away from the keepalive page (`access.cgi`),
    ///   e.g. to the portal's `redirect.cgi` (built-in login page firmware such as USG FLEX);
    /// - the answer is the login form.
    /// HTTP 401/403 and the `-1` answer of external-portal firmware are the default
    /// `PortalProfile.sessionExpired` rules, so users can see and change them.
    static func isSessionExpired(statusCode: Int, body: String, finalURL: URL?,
                                 expectedPage: String = "access.cgi") -> Bool {
        if let path = finalURL?.lastPathComponent.lowercased(), !path.isEmpty,
           !expectedPage.isEmpty, path != expectedPage.lowercased() {
            return true
        }
        return containsLoginForm(body)
    }

    /// Interprets the firewall's answer to `POST weblogin.cgi` (after redirects).
    ///
    /// Firmware answers a rejected login in one of two ways, both with HTTP 200:
    /// - External-portal templates redirect back to the login or error page with
    ///   `error_num=<code>` in the query string (0 = success, -1 … -10 = reasons, see
    ///   `message(forErrorNum:)`), via HTTP 302 or a script in the page.
    /// - The built-in login page of newer firmware (e.g. USG FLEX) returns the login
    ///   form again, with the reason ("Login denied") in `<p class="… redfont">`.
    /// Note: the old portal login page always contains a hidden
    /// `<span class="error">This is an error</span>`, so that text is never used.
    static func evaluateLoginResponse(finalURL: URL?, statusCode: Int, html: String) -> LoginOutcome {
        if let code = errorNum(in: finalURL) ?? errorNum(inHTML: html), code != "0" {
            return .rejected(message(forErrorNum: code))
        }
        // Got the login form back: not logged in
        if containsLoginForm(html) {
            return .rejected(message(forDeniedText: redFontText(in: html)))
        }
        let page = finalURL?.lastPathComponent.lowercased() ?? ""
        if page.hasPrefix("login") || page.hasPrefix("error") {
            return .rejected(String(localized: "Login failed — check username and password"))
        }
        guard statusCode == 200 || statusCode == 302 else {
            return .rejected(String(localized: "Login failed (HTTP \(statusCode)) — check username and password"))
        }
        // Error phrases ("login failed", …) are not checked here: they are the default
        // `PortalProfile.loginFailure` rules, so users can see and change them.
        return .success
    }
}

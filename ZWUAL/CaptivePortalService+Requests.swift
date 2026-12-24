import Foundation

// MARK: - Requests and the URLs they use (partly shared with the zwual-probe CLI)

extension CaptivePortalService {
    static var sessionConfiguration: URLSessionConfiguration {
        let config = URLSessionConfiguration.default
        config.httpCookieAcceptPolicy = .always
        config.httpCookieStorage = HTTPCookieStorage.shared
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        return config
    }

    // MARK: - Cookies

    static func clearCookies() {
        HTTPCookieStorage.shared.cookies?.forEach { HTTPCookieStorage.shared.deleteCookie($0) }
    }

    /// The request with the current cookies as a fixed header. It neither reads nor
    /// changes the cookie store anymore.
    static func takingCookiesAlong(_ request: URLRequest) -> URLRequest {
        var req = request
        req.httpShouldHandleCookies = false
        if let url = req.url, let cookies = HTTPCookieStorage.shared.cookies(for: url) {
            for (field, value) in HTTPCookie.requestHeaderFields(with: cookies) {
                req.setValue(value, forHTTPHeaderField: field)
            }
        }
        return req
    }

    // MARK: - Sending

    static func sendLogout(_ request: URLRequest?, session: URLSession,
                           profile: PortalProfile) async -> LogoutOutcome {
        guard let request,
              let (data, response) = try? await session.data(for: request) as (Data, URLResponse),
              let http = response as? HTTPURLResponse
        else { return .unknown }
        let answer = ProbedResponse(finalURL: http.url, statusCode: http.statusCode,
                                    body: String(decoding: data, as: UTF8.self))
        return evaluateLogout(answer, profile: profile)
    }

    /// Sends keepalives until the task is cancelled or the session has expired.
    func runKeepAlive(url: URL, profile: PortalProfile, session: URLSession,
                      every interval: TimeInterval, attempt: Int) async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(interval))
            guard !Task.isCancelled else { break }
            guard await keepAliveSaysExpired(url: url, profile: profile, session: session) else { continue }
            await setState(.disconnected,
                           error: String(localized: "Session expired — click to log in again"),
                           ifCurrent: attempt)
            break
        }
    }

    /// Sends one keepalive. A network error is not an expired session: the next try
    /// comes after the next interval.
    func keepAliveSaysExpired(url: URL, profile: PortalProfile, session: URLSession) async -> Bool {
        var req = URLRequest(url: url)
        req.setValue(Self.browserUserAgent, forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await session.data(for: req),
              let http = response as? HTTPURLResponse
        else { return false }
        let body = String(data: data, encoding: .utf8) ?? ""
        let answer = ProbedResponse(finalURL: http.url, statusCode: http.statusCode, body: body)
        return Self.isSessionExpired(answer, keepAliveURL: url, profile: profile)
    }

    // MARK: - URL helpers

    // MARK: - URLs

    /// True when the login page is HTTPS but makes the app send the password to a
    /// plain HTTP address. An absolute URL that the user entered in the Portal
    /// settings is their own choice and is allowed.
    static func isDowngrade(loginURL: URL, postURL: URL, profile: PortalProfile) -> Bool {
        guard loginURL.scheme?.lowercased() == "https", postURL.scheme?.lowercased() != "https" else { return false }
        let entered = URL(string: profile.loginPath.trimmingCharacters(in: .whitespacesAndNewlines))
        return entered?.scheme == nil || entered?.host == nil
    }

    /// gw_addr from the response URL (after redirects), or derived from the login URL.
    static func extractGwAddr(from response: URLResponse, fallback: URL) -> URL {
        if let respURL = response.url,
           let components = URLComponents(url: respURL, resolvingAgainstBaseURL: false),
           let gwParam = components.queryItems?.first(where: { $0.name == "gw_addr" })?.value,
           let gwURL = URL(string: gwParam) {
            return gwURL
        }
        // Fallback: scheme + host + port of the configured URL
        if var comps = URLComponents(url: fallback, resolvingAgainstBaseURL: false) {
            comps.path = ""
            comps.queryItems = nil
            comps.fragment = nil
            return comps.url ?? fallback
        }
        return fallback
    }

    static func extractQueryParam(_ name: String, from response: URLResponse) -> String? {
        guard let url = response.url,
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        else { return nil }
        return items.first(where: { $0.name == name })?.value
    }

    // MARK: - Requests (shared with the zwual-probe CLI)

    static let browserUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    /// `POST {gw_addr}/weblogin.cgi` (or the profile's login URL) with the credentials,
    /// in the profile's login body.
    static func makeLoginRequest(url: URL, username: String, password: String,
                                 mpIdx: String, referer: String, profile: PortalProfile) -> URLRequest {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue(browserUserAgent, forHTTPHeaderField: "User-Agent")
        req.setValue(referer, forHTTPHeaderField: "Referer")
        req.httpBody = profile.loginBody(username: username, password: password, mpIdx: mpIdx)
            .data(using: .utf8)
        return req
    }

    /// `POST {gw_addr}/setuser.cgi?external` with `perform=logout` (or the profile's
    /// logout URL and body). Nil when the profile's logout URL is empty or invalid.
    static func makeLogoutRequest(gwAddr: URL, mpIdx: String, profile: PortalProfile,
                                  timeout: TimeInterval) -> URLRequest? {
        guard let url = profile.logoutURL(gwAddr: gwAddr, mpIdx: mpIdx) else { return nil }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue(browserUserAgent, forHTTPHeaderField: "User-Agent")
        req.httpBody = profile.logoutBody(mpIdx: mpIdx).data(using: .utf8)
        return req
    }
}

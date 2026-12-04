import Foundation
import Combine

enum ConnectionState {
    case disconnected
    case connecting
    case connected
    case failed
}

class ZyWallService: ObservableObject {
    @Published var state: ConnectionState = .disconnected
    @Published var lastError: String?
    /// Set when the last login failed because the server's certificate is not trusted.
    @Published var untrustedCertificate: CertificateInfo?
    /// Set when the firewall rejected the login (wrong password, locked out, quota, …).
    @Published var loginError: String?

    private var urlSession: URLSession
    private let trustDelegate = CertificateTrustDelegate()
    private var keepAliveTask: Task<Void, Never>?

    // Bewaard na het ophalen van de login-pagina
    private var gwAddr: URL?
    private var mpIdx: String = "0"

    var isConfigured: Bool {
        let url  = UserDefaults.standard.string(forKey: "zyWallURL") ?? ""
        let user = UserDefaults.standard.string(forKey: "zyWallUsername") ?? ""
        let pass = KeychainHelper.getPassword(forKey: "zyWallPassword") ?? ""
        return !url.isEmpty && !user.isEmpty && !pass.isEmpty
    }

    init() {
        let config = URLSessionConfiguration.default
        config.httpCookieAcceptPolicy = .always
        config.httpCookieStorage = HTTPCookieStorage.shared
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        urlSession = URLSession(
            configuration: config,
            delegate: trustDelegate,
            delegateQueue: nil
        )
    }

    // MARK: - Login

    func login() async {
        guard
            let loginURLString = UserDefaults.standard.string(forKey: "zyWallURL"), !loginURLString.isEmpty,
            let username = UserDefaults.standard.string(forKey: "zyWallUsername"), !username.isEmpty,
            let password = KeychainHelper.getPassword(forKey: "zyWallPassword"), !password.isEmpty,
            let loginURL = URL(string: loginURLString)
        else {
            await setState(.failed, error: String(localized: "Configuration incomplete"))
            return
        }

        await setState(.connecting, error: nil)
        trustDelegate.reset()
        await MainActor.run {
            self.untrustedCertificate = nil
            self.loginError = nil
        }

        do {
            // Stap 1: Haal de login-pagina op om gw_addr en mp_idx te achterhalen.
            // De ZyWall stuurt de browser naar login.html?gw_addr=...&mp_idx=...
            var pageReq = URLRequest(url: loginURL)
            pageReq.setValue(Self.browserUserAgent, forHTTPHeaderField: "User-Agent")
            let (_, pageResponse) = try await urlSession.data(for: pageReq)

            // Na redirects staat gw_addr en mp_idx in de finale URL
            let resolvedGwAddr = Self.extractGwAddr(from: pageResponse, fallback: loginURL)
            let resolvedMpIdx  = Self.extractQueryParam("mp_idx", from: pageResponse) ?? "0"

            gwAddr = resolvedGwAddr
            mpIdx  = resolvedMpIdx

            // Stap 2: POST credentials naar {gw_addr}/weblogin.cgi
            let loginReq = Self.makeLoginRequest(gwAddr: resolvedGwAddr, username: username,
                                                 password: password, mpIdx: resolvedMpIdx,
                                                 referer: loginURLString)

            let (responseData, httpResponse) = try await urlSession.data(for: loginReq)
            let responseHTML = String(data: responseData, encoding: .utf8) ?? ""

            guard let http = httpResponse as? HTTPURLResponse else {
                await setState(.failed, error: String(localized: "Invalid response from server"))
                return
            }

            switch Self.evaluateLoginResponse(finalURL: http.url, statusCode: http.statusCode, html: responseHTML) {
            case .success:
                await setState(.connected, error: nil)
                // Stap 3: Houd sessie levend via {gw_addr}/access.cgi?callback=getTimes
                startKeepAlive(url: Self.keepAliveURL(gwAddr: resolvedGwAddr))
            case .rejected(let message):
                // Firewall said no: back to "not connected" and show the reason in Settings
                gwAddr = nil
                mpIdx  = "0"
                await MainActor.run { self.loginError = message }
                await setState(.disconnected, error: message)
            }

        } catch {
            if let cert = trustDelegate.rejectedCertificate {
                await MainActor.run { self.untrustedCertificate = cert }
                await setState(.failed, error: String(localized: "The certificate of \(cert.host) is not trusted. Review and accept it in Settings."))
            } else {
                await setState(.failed, error: friendlyError(error, url: loginURLString))
            }
        }
    }

    // MARK: - Certificates

    enum CertificateStatus: Equatable {
        case notTLS
        case systemTrusted
        case accepted(CertificateInfo?)
        case untrusted(CertificateInfo)
        case failed(String)
    }

    /// Connects to `urlString` with a fresh session and reports how its certificate is trusted.
    func checkCertificate(urlString: String) async -> CertificateStatus {
        guard let url = URL(string: urlString), let scheme = url.scheme?.lowercased(),
              let host = url.host?.lowercased()
        else { return .failed(String(localized: "The login URL is not valid")) }
        guard scheme == "https" else { return .notTLS }

        let delegate = CertificateTrustDelegate()
        let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        var req = URLRequest(url: url, timeoutInterval: 10)
        req.setValue(Self.browserUserAgent, forHTTPHeaderField: "User-Agent")
        do {
            _ = try await session.data(for: req)
        } catch {
            if let cert = delegate.rejectedCertificate { return .untrusted(cert) }
            return .failed(friendlyError(error, url: urlString))
        }
        switch delegate.decision(forHost: host) {
        case .accepted?:                 return .accepted(nil)
        case .untrusted(let cert)?:      return .untrusted(cert)
        case .systemTrusted?, nil:       return .systemTrusted
        }
    }

    /// Accept this exact certificate for its host from now on.
    func acceptCertificate(_ cert: CertificateInfo) {
        CertificateTrustStore.accept(cert)
        if untrustedCertificate == cert { untrustedCertificate = nil }
    }

    func forgetCertificate(host: String) {
        CertificateTrustStore.forget(host: host)
    }

    // MARK: - Logout

    /// True while there is a firewall session that a logout request should end.
    var hasActiveSession: Bool { gwAddr != nil }

    /// Ends the session. Local state is reset at once; the logout request runs in the
    /// background. The returned task finishes when that request is done (or timed out)
    /// and the cookies are cleared, so callers such as app termination can wait for it.
    @discardableResult
    func logout(timeout: TimeInterval = 8) -> Task<Void, Never> {
        keepAliveTask?.cancel()
        keepAliveTask = nil

        // Leg gw_addr en mp_idx vast voordat we ze resetten
        let gw = gwAddr
        let mp = mpIdx
        let session = urlSession

        gwAddr = nil
        mpIdx = "0"

        // UI direct naar wit
        DispatchQueue.main.async {
            self.state = .disconnected
            self.lastError = nil
        }

        // POST logout naar ZyWall in achtergrond.
        // Cookies worden PAS gewist nadat het verzoek verstuurd is,
        // zodat de ZyWall de sessie herkent en correct uitlogt.
        return Task.detached {
            if let gw {
                let req = Self.makeLogoutRequest(gwAddr: gw, mpIdx: mp, timeout: timeout)
                _ = try? await session.data(for: req)
            }
            // Cookies wissen ná het verzoek
            await MainActor.run {
                HTTPCookieStorage.shared.cookies?.forEach { HTTPCookieStorage.shared.deleteCookie($0) }
            }
        }
    }

    // MARK: - Keepalive

    private func startKeepAlive(url: URL) {
        keepAliveTask?.cancel()
        keepAliveTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 30_000_000_000) // 30 seconden
                guard !Task.isCancelled else { break }
                await sendKeepAlive(url: url)
            }
        }
    }

    private func sendKeepAlive(url: URL) async {
        do {
            var req = URLRequest(url: url)
            req.setValue(Self.browserUserAgent, forHTTPHeaderField: "User-Agent")
            let (data, response) = try await urlSession.data(for: req)
            if let http = response as? HTTPURLResponse {
                let body = String(data: data, encoding: .utf8) ?? ""
                if Self.isSessionExpired(statusCode: http.statusCode, body: body, finalURL: http.url) {
                    await setState(.disconnected, error: String(localized: "Session expired — click to log in again"))
                    keepAliveTask?.cancel()
                }
            }
        } catch {
            // Tijdelijk netwerkprobleem — volgende poging over 30 seconden
        }
    }

    // MARK: - URL helpers

    /// Extraheer gw_addr uit de response URL (na redirects) of leid het af van de login-URL.
    static func extractGwAddr(from response: URLResponse, fallback: URL) -> URL {
        if let respURL = response.url,
           let components = URLComponents(url: respURL, resolvingAgainstBaseURL: false),
           let gwParam = components.queryItems?.first(where: { $0.name == "gw_addr" })?.value,
           let gwURL = URL(string: gwParam) {
            return gwURL
        }
        // Fallback: scheme+host+port van de geconfigureerde URL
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

    // MARK: - State helper

    private func setState(_ newState: ConnectionState, error: String?) async {
        await MainActor.run {
            self.state = newState
            self.lastError = error
        }
    }

    // MARK: - Response parsing

    static let browserUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    // MARK: - Requests (shared with the zwual-probe CLI)

    /// `POST {gw_addr}/weblogin.cgi` with the credentials.
    static func makeLoginRequest(gwAddr: URL, username: String, password: String,
                                 mpIdx: String, referer: String) -> URLRequest {
        var req = URLRequest(url: gwAddr.appendingPathComponent("weblogin.cgi"))
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue(browserUserAgent, forHTTPHeaderField: "User-Agent")
        req.setValue(referer, forHTTPHeaderField: "Referer")
        let body = "username=\(username.formEncoded)&password=\(password.formEncoded)&mp_idx=\(mpIdx)"
        req.httpBody = body.data(using: .utf8)
        return req
    }

    /// `{gw_addr}/access.cgi?callback=getTimes`
    static func keepAliveURL(gwAddr: URL) -> URL {
        gwAddr.appendingPathComponent("access.cgi")
            .appending(queryItems: [URLQueryItem(name: "callback", value: "getTimes")])
    }

    /// `POST {gw_addr}/setuser.cgi?external` with `perform=logout`.
    static func makeLogoutRequest(gwAddr: URL, mpIdx: String, timeout: TimeInterval) -> URLRequest {
        var comps = URLComponents(url: gwAddr.appendingPathComponent("setuser.cgi"),
                                  resolvingAgainstBaseURL: false)!
        comps.percentEncodedQuery = "external"
        var req = URLRequest(url: comps.url!, timeoutInterval: timeout)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue(browserUserAgent, forHTTPHeaderField: "User-Agent")
        req.httpBody = "perform=logout&mp_idx=\(mpIdx)".data(using: .utf8)
        return req
    }

    /// The keepalive answer means the session is gone:
    /// - HTTP 401/403, or the firewall returns -1 (external-portal firmware);
    /// - the request was redirected away from access.cgi, e.g. to the portal's
    ///   `redirect.cgi` (built-in login page firmware such as USG FLEX);
    /// - the answer is the login form.
    static func isSessionExpired(statusCode: Int, body: String, finalURL: URL?) -> Bool {
        if statusCode == 401 || statusCode == 403 { return true }
        if body.contains("\"-1\"") || body.contains("=-1") { return true }
        if let path = finalURL?.lastPathComponent.lowercased(), !path.isEmpty, path != "access.cgi" {
            return true
        }
        return containsLoginForm(body)
    }

    enum LoginOutcome: Equatable {
        case success
        case rejected(String)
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
        let lower = html.lowercased()
        let markers = ["invalid password", "invalid username", "login failed", "authentication failed"]
        if markers.contains(where: { lower.contains($0) }) {
            return .rejected(String(localized: "Login failed — check username and password"))
        }
        return .success
    }

    private static func errorNum(in url: URL?) -> String? {
        guard let url,
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        else { return nil }
        return items.first(where: { $0.name.lowercased() == "error_num" })?.value
    }

    private static func errorNum(inHTML html: String) -> String? {
        firstMatch(#"error_num=(-?\d+)"#, in: html, group: 1)
    }

    private static func firstMatch(_ pattern: String, in html: String, group: Int = 0) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
              let range = Range(match.range(at: group), in: html)
        else { return nil }
        return String(html[range])
    }

    /// A `<form name="login">` with a password field.
    static func containsLoginForm(_ html: String) -> Bool {
        firstMatch(#"<form[^>]*\bname\s*=\s*["']login["']"#, in: html) != nil
            && firstMatch(#"type\s*=\s*["']password["']"#, in: html) != nil
    }

    /// Text of the first non-empty element with class `redfont` (where the built-in
    /// login page puts its error message), or nil.
    static func redFontText(in html: String) -> String? {
        guard let raw = firstMatch(#"class\s*=\s*["'][^"']*\bredfont\b[^"']*["'][^>]*>\s*([^<]+?)\s*<"#,
                                   in: html, group: 1)
        else { return nil }
        let text = raw
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    static func message(forDeniedText text: String?) -> String {
        guard let text else { return String(localized: "Login failed — check username and password") }
        if text.lowercased().contains("denied") {
            return String(localized: "Login denied — check username and password.")
        }
        return String(localized: "The firewall refused the login: \(text)")
    }

    /// Error codes as defined by the portal's own error page.
    static func message(forErrorNum code: String) -> String {
        switch code {
        case "-1":  return String(localized: "Incorrect username or password.")
        case "-2":  return String(localized: "This address is temporarily locked out after too many failed logins.")
        case "-3":  return String(localized: "The maximum number of simultaneous logins has been reached.")
        case "-4":  return String(localized: "You are not allowed to log in. Contact your administrator.")
        case "-5":  return String(localized: "The account has expired.")
        case "-6":  return String(localized: "The allowed time period has run out.")
        case "-7":  return String(localized: "The total data quota has been used up.")
        case "-8":  return String(localized: "The upload quota has been used up.")
        case "-9":  return String(localized: "The download quota has been used up.")
        case "-10": return String(localized: "The maximum number of logins has been reached. Contact your administrator.")
        default:    return String(localized: "Login failed (firewall error \(code)).")
        }
    }

    // MARK: - Error formatting

    private func friendlyError(_ error: Error, url: String) -> String {
        let ns = error as NSError
        switch ns.code {
        case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost:
            return String(localized: "Cannot reach \(url). Check that the URL is correct, the ZyWall is reachable, and that HTTP/HTTPS and the port number are right.")
        case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed:
            return String(localized: "Host name not found: \(url)\nTip: use the IP address instead of a host name.")
        case NSURLErrorTimedOut:
            return String(localized: "Connection timed out. Is the ZyWall reachable at this address?")
        case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateUntrusted:
            return String(localized: "TLS error: \(ns.localizedDescription)\nTip: check that HTTPS is correct, or use HTTP.")
        case NSURLErrorCannotConnectToHost:
            return String(localized: "Connection refused by \(url). Check the port number.")
        default:
            return String(localized: "\(ns.localizedDescription) (error code \(ns.code))")
        }
    }
}

// MARK: - String helpers

private extension String {
    /// Percent-encodes for application/x-www-form-urlencoded bodies.
    /// `.urlQueryAllowed` alone leaves `&`, `+`, `=` etc. unescaped, which
    /// would break passwords containing those characters.
    var formEncoded: String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return addingPercentEncoding(withAllowedCharacters: allowed) ?? self
    }
}

// MARK: - URL helpers

private extension URL {
    func appending(queryItems items: [URLQueryItem]) -> URL {
        guard var comps = URLComponents(url: self, resolvingAgainstBaseURL: false) else { return self }
        comps.queryItems = (comps.queryItems ?? []) + items
        return comps.url ?? self
    }
}

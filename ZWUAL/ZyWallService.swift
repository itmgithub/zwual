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
        await MainActor.run { self.untrustedCertificate = nil }

        do {
            // Stap 1: Haal de login-pagina op om gw_addr en mp_idx te achterhalen.
            // De ZyWall stuurt de browser naar login.html?gw_addr=...&mp_idx=...
            var pageReq = URLRequest(url: loginURL)
            pageReq.setValue(browserUserAgent, forHTTPHeaderField: "User-Agent")
            let (_, pageResponse) = try await urlSession.data(for: pageReq)

            // Na redirects staat gw_addr en mp_idx in de finale URL
            let resolvedGwAddr = extractGwAddr(from: pageResponse, fallback: loginURL)
            let resolvedMpIdx  = extractQueryParam("mp_idx", from: pageResponse) ?? "0"

            gwAddr = resolvedGwAddr
            mpIdx  = resolvedMpIdx

            // Stap 2: POST credentials naar {gw_addr}/weblogin.cgi
            let webLoginURL = resolvedGwAddr.appendingPathComponent("weblogin.cgi")
            var loginReq = URLRequest(url: webLoginURL)
            loginReq.httpMethod = "POST"
            loginReq.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            loginReq.setValue(browserUserAgent, forHTTPHeaderField: "User-Agent")
            loginReq.setValue(loginURLString, forHTTPHeaderField: "Referer")

            let body = "username=\(username.formEncoded)&password=\(password.formEncoded)&mp_idx=\(resolvedMpIdx)"
            loginReq.httpBody = body.data(using: .utf8)

            let (responseData, httpResponse) = try await urlSession.data(for: loginReq)
            let responseHTML = String(data: responseData, encoding: .utf8) ?? ""

            guard let http = httpResponse as? HTTPURLResponse else {
                await setState(.failed, error: String(localized: "Invalid response from server"))
                return
            }

            if !containsLoginError(responseHTML) && (http.statusCode == 200 || http.statusCode == 302) {
                await setState(.connected, error: nil)
                // Stap 3: Houd sessie levend via {gw_addr}/access.cgi?callback=getTimes
                let keepAliveURL = resolvedGwAddr.appendingPathComponent("access.cgi")
                    .appending(queryItems: [URLQueryItem(name: "callback", value: "getTimes")])
                startKeepAlive(url: keepAliveURL)
            } else {
                let msg = extractErrorMessage(from: responseHTML)
                    ?? String(localized: "Login failed (HTTP \(http.statusCode)) — check username and password")
                await setState(.failed, error: msg)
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
        req.setValue(browserUserAgent, forHTTPHeaderField: "User-Agent")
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
        let ua = browserUserAgent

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
                // Bouw URL: {gw_addr}/setuser.cgi?external
                var comps = URLComponents(url: gw.appendingPathComponent("setuser.cgi"),
                                          resolvingAgainstBaseURL: false)
                comps?.percentEncodedQuery = "external"
                if let logoutURL = comps?.url {
                    var req = URLRequest(url: logoutURL, timeoutInterval: timeout)
                    req.httpMethod = "POST"
                    req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
                    req.setValue(ua, forHTTPHeaderField: "User-Agent")
                    req.httpBody = "perform=logout&mp_idx=\(mp)".data(using: .utf8)
                    _ = try? await session.data(for: req)
                }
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
            req.setValue(browserUserAgent, forHTTPHeaderField: "User-Agent")
            let (data, response) = try await urlSession.data(for: req)
            if let http = response as? HTTPURLResponse {
                let body = String(data: data, encoding: .utf8) ?? ""
                // ZyWall geeft -1 terug als sessie verlopen is
                if http.statusCode == 401 || http.statusCode == 403
                    || body.contains("\"-1\"") || body.contains("=-1") {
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
    private func extractGwAddr(from response: URLResponse, fallback: URL) -> URL {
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

    private func extractQueryParam(_ name: String, from response: URLResponse) -> String? {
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

    private var browserUserAgent: String {
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
    }

    private func containsLoginError(_ html: String) -> Bool {
        let lower = html.lowercased()
        return ["invalid password", "invalid username", "incorrect", "login failed",
                "authentication failed", "error_num="].contains(where: { lower.contains($0) })
    }

    private func extractErrorMessage(from html: String) -> String? {
        let patterns = [
            #"class\s*=\s*["'][^"']*error[^"']*["'][^>]*>\s*([^<]{5,200})\s*<"#,
            #"class\s*=\s*["'][^"']*alert[^"']*["'][^>]*>\s*([^<]{5,200})\s*<"#,
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
               let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
               let range = Range(match.range(at: 1), in: html) {
                return String(html[range]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return nil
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

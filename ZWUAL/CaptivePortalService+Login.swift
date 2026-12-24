import Foundation

// MARK: - Login steps

extension CaptivePortalService {
    var isConfigured: Bool {
        let url  = UserDefaults.standard.string(forKey: DefaultsKey.loginURL) ?? ""
        let user = UserDefaults.standard.string(forKey: DefaultsKey.username) ?? ""
        let pass = KeychainHelper.password(forKey: KeychainKey.password) ?? ""
        return !url.isEmpty && !user.isEmpty && !pass.isEmpty
    }

    /// The network part of `login()`; reports its result through the methods in
    /// CaptivePortalService.swift, which drop it when `attempt` was overtaken.
    func performLogin(attempt: Int, session: URLSession) async {
        guard
            let loginURLString = UserDefaults.standard.string(forKey: DefaultsKey.loginURL), !loginURLString.isEmpty,
            let username = UserDefaults.standard.string(forKey: DefaultsKey.username), !username.isEmpty,
            let password = KeychainHelper.password(forKey: KeychainKey.password), !password.isEmpty,
            let loginURL = URL(string: loginURLString)
        else {
            await setState(.failed, error: String(localized: "Configuration incomplete"), ifCurrent: attempt)
            return
        }

        let profile = PortalProfile.load()
        trustDelegate.reset()

        do {
            // Step 1: fetch the login page to find gw_addr and mp_idx. The captive
            // portal redirects the browser to login.html?gw_addr=…&mp_idx=…
            var pageReq = URLRequest(url: loginURL)
            pageReq.setValue(Self.browserUserAgent, forHTTPHeaderField: "User-Agent")
            let (_, pageResponse) = try await session.data(for: pageReq)

            // After the redirects, gw_addr and mp_idx are in the final URL
            let resolvedGwAddr = Self.extractGwAddr(from: pageResponse, fallback: loginURL)
            let resolvedMpIdx  = Self.extractQueryParam("mp_idx", from: pageResponse) ?? "0"

            guard let postURL      = profile.loginURL(gwAddr: resolvedGwAddr, mpIdx: resolvedMpIdx),
                  let keepAliveURL = profile.keepAliveURL(gwAddr: resolvedGwAddr, mpIdx: resolvedMpIdx)
            else {
                await setState(.failed, error: String(localized: "The portal URLs in Settings are not valid"),
                               ifCurrent: attempt)
                return
            }

            // Never send the password unencrypted when the user configured HTTPS (OWASP)
            guard !Self.isDowngrade(loginURL: loginURL, postURL: postURL, profile: profile) else {
                await loginRejected(Self.downgradeMessage, attempt: attempt)
                return
            }

            // Stored before the login request, so a logout (or quitting) from here on
            // also ends a session the firewall may be creating right now.
            guard await beginSession(gwAddr: resolvedGwAddr, mpIdx: resolvedMpIdx,
                                     profile: profile, attempt: attempt)
            else { return }

            // Step 2: POST the credentials to {gw_addr}/weblogin.cgi (or the profile's URL)
            let loginReq = Self.makeLoginRequest(url: postURL, username: username,
                                                 password: password, mpIdx: resolvedMpIdx,
                                                 referer: loginURLString, profile: profile)

            let (responseData, httpResponse) = try await session.data(for: loginReq)
            let responseHTML = String(data: responseData, encoding: .utf8) ?? ""

            guard let http = httpResponse as? HTTPURLResponse else {
                await setState(.failed, error: String(localized: "Invalid response from server"), ifCurrent: attempt)
                return
            }

            let answer = ProbedResponse(finalURL: http.url, statusCode: http.statusCode, body: responseHTML)
            switch Self.evaluateLogin(answer, profile: profile) {
            case .success:
                await loginSucceeded(keepAliveURL: keepAliveURL, profile: profile, attempt: attempt)
            case .rejected(let message):
                await loginRejected(message, attempt: attempt)
            }

        } catch {
            if let cert = trustDelegate.rejectedCertificate {
                await certificateRejected(cert, attempt: attempt)
            } else {
                await setState(.failed, error: friendlyError(error, url: loginURLString), ifCurrent: attempt)
            }
        }
    }
}

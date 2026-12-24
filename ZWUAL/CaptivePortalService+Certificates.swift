import Foundation

// MARK: - Certificates

extension CaptivePortalService {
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

    /// Withdraws the trust in the certificate accepted for `host`, effective at once: a
    /// session with that firewall, or a login that is still running, is ended, and later
    /// requests do not reuse a connection approved with the certificate. Call on the
    /// main thread.
    func forgetCertificate(host: String) {
        CertificateTrustStore.forget(host: host)
        // The logout request still goes over the old session, which has the connection.
        if activeHost == host.lowercased() || state == .connecting { logout() }
        renewSession()
    }
}

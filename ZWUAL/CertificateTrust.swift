import Foundation
import Security
import CryptoKit

// MARK: - Certificate info

/// The leaf certificate a server presented, identified by its SHA-256 fingerprint.
struct CertificateInfo: Equatable {
    let host: String
    let subject: String
    let fingerprint: String   // SHA-256 of the DER data, "AB:CD:…"

    init(host: String, subject: String, fingerprint: String) {
        self.host = host.lowercased()
        self.subject = subject
        self.fingerprint = fingerprint
    }

    init?(trust: SecTrust, host: String) {
        guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let leaf = chain.first
        else { return nil }
        let der = SecCertificateCopyData(leaf) as Data
        self.host = host.lowercased()
        self.subject = (SecCertificateCopySubjectSummary(leaf) as String?) ?? "?"
        self.fingerprint = SHA256.hash(data: der)
            .map { String(format: "%02X", $0) }
            .joined(separator: ":")
    }
}

// MARK: - Accepted (pinned) certificates

/// Certificates the user explicitly accepted, stored per host as a SHA-256 fingerprint.
/// Only consulted when the system does not trust the certificate itself.
enum CertificateTrustStore {
    private static var all: [String: String] {
        UserDefaults.standard.dictionary(forKey: DefaultsKey.acceptedCertificates) as? [String: String] ?? [:]
    }

    static func acceptedFingerprint(forHost host: String) -> String? {
        all[host.lowercased()]
    }

    static func accept(_ info: CertificateInfo) {
        var dict = all
        dict[info.host] = info.fingerprint
        UserDefaults.standard.set(dict, forKey: DefaultsKey.acceptedCertificates)
    }

    static func forget(host: String) {
        var dict = all
        dict.removeValue(forKey: host.lowercased())
        UserDefaults.standard.set(dict, forKey: DefaultsKey.acceptedCertificates)
    }
}

// MARK: - URLSession delegate

enum TrustDecision {
    case systemTrusted
    case accepted
    case untrusted(CertificateInfo)
}

/// Accepts certificates the system trusts, plus certificates whose fingerprint the
/// user accepted for that host. Anything else is rejected and remembered, so the
/// UI can show it and offer to accept it.
final class CertificateTrustDelegate: NSObject, URLSessionTaskDelegate {
    private let lock = NSLock()
    private var decisions: [String: TrustDecision] = [:]

    func reset() {
        lock.withLock { decisions.removeAll() }
    }

    func decision(forHost host: String) -> TrustDecision? {
        lock.withLock { decisions[host.lowercased()] }
    }

    /// The first certificate rejected since the last `reset()`, if any.
    var rejectedCertificate: CertificateInfo? {
        lock.withLock {
            for case .untrusted(let info) in decisions.values { return info }
            return nil
        }
    }

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust
        else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        let host = challenge.protectionSpace.host.lowercased()

        // 1. Valid certificate according to the system: always fine.
        if SecTrustEvaluateWithError(trust, nil) {
            record(.systemTrusted, for: host)
            completionHandler(.useCredential, URLCredential(trust: trust))
            return
        }

        // 2. Not valid, but exactly the certificate the user accepted for this host.
        guard let info = CertificateInfo(trust: trust, host: host) else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        if CertificateTrustStore.acceptedFingerprint(forHost: host) == info.fingerprint {
            record(.accepted, for: host)
            completionHandler(.useCredential, URLCredential(trust: trust))
            return
        }

        // 3. Unknown or changed invalid certificate: refuse.
        record(.untrusted(info), for: host)
        completionHandler(.cancelAuthenticationChallenge, nil)
    }

    /// Follows redirects, except one that would repeat a POST (the login, with the
    /// password) from HTTPS to plain HTTP. The redirect itself is then the answer.
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        let downgrade = response.url?.scheme?.lowercased() == "https" && request.url?.scheme?.lowercased() != "https"
        completionHandler(downgrade && request.httpMethod == "POST" ? nil : request)
    }

    private func record(_ decision: TrustDecision, for host: String) {
        lock.withLock { decisions[host] = decision }
    }
}

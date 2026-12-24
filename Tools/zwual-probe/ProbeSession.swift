import Foundation
import Security

// MARK: - Session that records redirects and certificates (and accepts any certificate)

final class ProbeDelegate: NSObject, URLSessionTaskDelegate {
    private let lock = NSLock()
    private var _redirects: [(Int, URL)] = []
    private var _certs: [String: (info: CertificateInfo, trusted: Bool)] = [:]

    var redirects: [(Int, URL)] { lock.withLock { _redirects } }
    var certs: [String: (info: CertificateInfo, trusted: Bool)] { lock.withLock { _certs } }
    func resetRedirects() { lock.withLock { _redirects.removeAll() } }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        if let url = request.url { lock.withLock { _redirects.append((response.statusCode, url)) } }
        completionHandler(request)
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust
        else { return completionHandler(.performDefaultHandling, nil) }
        let host = challenge.protectionSpace.host.lowercased()
        let trusted = SecTrustEvaluateWithError(trust, nil)
        if let info = CertificateInfo(trust: trust, host: host) {
            lock.withLock { _certs[host] = (info, trusted) }
        }
        // A probe must see the pages even with a self-signed certificate; the app does not.
        completionHandler(.useCredential, URLCredential(trust: trust))
    }
}

/// Sends the probe's requests, and saves the answers when a dump directory is given.
final class ProbeSession {
    let delegate = ProbeDelegate()
    private let session: URLSession
    private let dumpDir: URL?
    private var dumpCounter = 0

    init(dumpDir: URL?) {
        self.dumpDir = dumpDir
        let config = URLSessionConfiguration.ephemeral   // own in-memory cookie store
        config.timeoutIntervalForRequest = 10
        session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    }

    @MainActor func fetch(_ req: URLRequest, name: String) async -> Fetched? {
        var req = req
        req.setValue(CaptivePortalService.browserUserAgent, forHTTPHeaderField: "User-Agent")
        delegate.resetRedirects()
        do {
            let (data, resp) = try await session.data(for: req)
            let http = resp as? HTTPURLResponse
            let f = Fetched(url: http?.url, status: http?.statusCode ?? 0,
                            body: String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self))
            if let dumpDir {
                dumpCounter += 1
                let file = dumpDir.appendingPathComponent(String(format: "%02d-%@.html", dumpCounter, name))
                let header = "<!-- \(req.httpMethod ?? "GET") \(req.url?.absoluteString ?? "") → \(f.status) \(f.url?.absoluteString ?? "") -->\n"
                try? (header + f.body).write(to: file, atomically: true, encoding: .utf8)
                line("saved", file.path)
            }
            return f
        } catch {
            line("ERROR", (error as NSError).localizedDescription)
            return nil
        }
    }
}

// zwual-probe — checks a ZyWALL/USG web-auth portal the same way the ZWUAL app does,
// and prints what it finds, so you can see which pages and answers your firmware uses.
//
// Build:  Tools/build-probe.sh
// Usage:  zwual-probe <login-url> [--user NAME] [--no-logout] [--dump DIR]
//
// Without --user only harmless GET requests are made. With --user the password is
// asked for (not echoed), a real login is tried, and the session is logged out again.
// All judgements come from the app's own code (ZyWallService / CertificateTrust).

import Foundation
import Security

// MARK: - Arguments

func usage() -> Never {
    print("""
    usage: zwual-probe <login-url> [--user NAME] [--no-logout] [--dump DIR]

      <login-url>   the portal login page, e.g. https://192.168.1.1/
      --user NAME   also test a real login as NAME (password is asked for)
      --no-logout   with --user: stay logged in afterwards
      --dump DIR    save every received page in DIR (to compare firmware;
                    pages can contain your user name, so do not publish them)
    """)
    exit(1)
}

var args = Array(CommandLine.arguments.dropFirst())
var user: String?
var logoutAfter = true
var urlArg: String?
var dumpDir: URL?
while !args.isEmpty {
    let a = args.removeFirst()
    switch a {
    case "--user":
        if args.isEmpty { usage() }
        user = args.removeFirst()
    case "--no-logout": logoutAfter = false
    case "--dump":
        if args.isEmpty { usage() }
        dumpDir = URL(fileURLWithPath: args.removeFirst(), isDirectory: true)
        try? FileManager.default.createDirectory(at: dumpDir!, withIntermediateDirectories: true)
    case "-h", "--help": usage()
    default:            if urlArg == nil, !a.hasPrefix("-") { urlArg = a } else { usage() }
    }
}
guard let urlArg, let loginURL = URL(string: urlArg), loginURL.scheme != nil, loginURL.host != nil
else { usage() }

// MARK: - Output helpers

func heading(_ s: String) { print("\n== \(s)") }
func line(_ label: String, _ value: String) {
    print("  " + label.padding(toLength: 14, withPad: " ", startingAt: 0) + value)
}
func snippet(_ s: String, _ max: Int = 160) -> String {
    let flat = s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        .trimmingCharacters(in: .whitespaces)
    return flat.count > max ? String(flat.prefix(max)) + "…" : flat
}
func firstGroup(_ pattern: String, _ text: String) -> String? {
    guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
          let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
          let r = Range(m.range(at: 1), in: text) else { return nil }
    let v = text[r].trimmingCharacters(in: .whitespacesAndNewlines)
    return v.isEmpty ? nil : v
}

/// Short description of a page: which kind of login page it is and what it says.
func describe(_ html: String, url: URL?) -> String {
    var parts: [String] = []
    if let model = firstGroup(#"model_title"[^>]*>([^<]+)<"#, html) { parts.append("model \"\(model)\"") }
    if ZyWallService.containsLoginForm(html) { parts.append("login form") }
    if let msg = ZyWallService.redFontText(in: html) { parts.append("message \"\(msg)\"") }
    if let url, let code = URLComponents(url: url, resolvingAgainstBaseURL: false)?
        .queryItems?.first(where: { $0.name.lowercased() == "error_num" })?.value {
        parts.append("error_num=\(code)")
    }
    if html.contains("weblogin.cgi") { parts.append("refers to weblogin.cgi") }
    if parts.isEmpty, let title = firstGroup(#"<title>([^<]*)</title>"#, html) { parts.append("title \"\(title)\"") }
    return parts.isEmpty ? "(\(html.count) bytes, nothing recognised)" : parts.joined(separator: ", ")
}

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

let delegate = ProbeDelegate()
let config = URLSessionConfiguration.ephemeral   // own in-memory cookie store
config.timeoutIntervalForRequest = 10
let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)

struct Fetched { let url: URL?; let status: Int; let body: String }

var dumpCounter = 0

@MainActor func fetch(_ req: URLRequest, name: String) async -> Fetched? {
    var req = req
    req.setValue(ZyWallService.browserUserAgent, forHTTPHeaderField: "User-Agent")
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

func printResponse(_ f: Fetched) {
    for (code, url) in delegate.redirects { line("redirect", "\(code) → \(url.absoluteString)") }
    line("final", "\(f.status)  \(f.url?.absoluteString ?? "?")")
    line("page", describe(f.body, url: f.url))
}

// MARK: - Probe

print("zwual-probe — \(loginURL.absoluteString)")
var exitCode: Int32 = 0

// 1. Login page
heading("1. Login page (GET)")
guard let page = await fetch(URLRequest(url: loginURL), name: "login-page") else { exit(1) }
printResponse(page)
let pageResponse = HTTPURLResponse(url: page.url ?? loginURL, statusCode: page.status, httpVersion: nil, headerFields: nil)!
let gwAddr = ZyWallService.extractGwAddr(from: pageResponse, fallback: loginURL)
let mpIdx  = ZyWallService.extractQueryParam("mp_idx", from: pageResponse) ?? "0"
let gwFromRedirect = ZyWallService.extractQueryParam("gw_addr", from: pageResponse) != nil
line("gw_addr", "\(gwAddr.absoluteString)  (\(gwFromRedirect ? "from redirect" : "derived from the URL"))")
line("mp_idx", mpIdx)

// 2. Certificates
heading("2. Certificates")
if delegate.certs.isEmpty {
    line("TLS", "none (plain HTTP)")
} else {
    for (host, c) in delegate.certs.sorted(by: { $0.key < $1.key }) {
        line("host", host)
        line("trusted", c.trusted
             ? "yes, macOS trusts it"
             : "NO (self-signed, expired or wrong name) — accept it in ZWUAL Settings")
        line("subject", c.info.subject)
        line("SHA-256", c.info.fingerprint)
    }
}

// 3. Endpoints without a session
heading("3. Endpoints, not logged in (GET)")
print("  weblogin.cgi")
if let f = await fetch(URLRequest(url: gwAddr.appendingPathComponent("weblogin.cgi")), name: "weblogin-get") { printResponse(f) }
print("  keepalive (access.cgi?callback=getTimes)")
let keepAlive = ZyWallService.keepAliveURL(gwAddr: gwAddr)
if let f = await fetch(URLRequest(url: keepAlive), name: "keepalive-no-session") {
    line("final", "\(f.status)  \(f.url?.absoluteString ?? "?")")
    line("body", snippet(f.body))
    let expired = ZyWallService.isSessionExpired(statusCode: f.status, body: f.body, finalURL: f.url)
    line("app sees", expired
         ? "session expired (correct: there is no session)"
         : "session ACTIVE — the app could not detect an expired session on this firmware")
}

// 4. Real login
if let user {
    heading("4. Login as \"\(user)\" (POST weblogin.cgi)")
    guard let pw = getpass("  Password: ").map({ String(cString: $0) }), !pw.isEmpty else {
        print("  no password given, skipped"); exit(exitCode)
    }
    let req = ZyWallService.makeLoginRequest(gwAddr: gwAddr, username: user, password: pw,
                                             mpIdx: mpIdx, referer: loginURL.absoluteString)
    if let f = await fetch(req, name: "login-post") {
        printResponse(f)
        switch ZyWallService.evaluateLoginResponse(finalURL: f.url, statusCode: f.status, html: f.body) {
        case .rejected(let msg):
            line("app verdict", "REJECTED — \(msg)")
            exitCode = 2
        case .success:
            line("app verdict", "SUCCESS — the app would show \"connected\"")
            if let k = await fetch(URLRequest(url: keepAlive), name: "keepalive-after-login") {
                line("keepalive", "\(k.status)  \(snippet(k.body))")
                line("app sees", ZyWallService.isSessionExpired(statusCode: k.status, body: k.body, finalURL: k.url)
                     ? "session EXPIRED — the app would disconnect after 30 s"
                     : "session active (correct)")
            }
            if logoutAfter {
                let out = ZyWallService.makeLogoutRequest(gwAddr: gwAddr, mpIdx: mpIdx, timeout: 10)
                if let o = await fetch(out, name: "logout") { line("logout", "\(o.status)  \(o.url?.absoluteString ?? "?")") }
            } else {
                line("logout", "skipped (--no-logout)")
            }
        }
    } else {
        exitCode = 1
    }
} else {
    heading("4. Login")
    print("  skipped — add --user NAME to test a real login")
}
print("")
exit(exitCode)

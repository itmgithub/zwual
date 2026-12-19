// zwual-probe — checks a ZyWALL/USG web-auth portal the same way the ZWUAL app does,
// and prints what it finds, so you can see which pages and answers your firmware uses.
//
// Build:  Tools/build-probe.sh
// Usage:  zwual-probe <login-url> [--user NAME] [--no-logout] [--dump DIR]
//                      [--profile FILE|-] [--print-profile]
//
// Without --user only harmless GET requests are made. With --user the password is
// asked for (not echoed), a real login is tried, and the session is logged out again.
// All judgements come from the app's own code (CaptivePortalService / CertificateTrust /
// PortalProfile), with the same portal profile (URLs and rules) as in the app's Settings.

import Foundation
import Security

// MARK: - Arguments

func usage() -> Never {
    print("""
    usage: zwual-probe <login-url> [--user NAME] [--no-logout] [--dump DIR]
                       [--profile FILE|-] [--print-profile]

      <login-url>      the portal login page, e.g. https://192.168.1.1/
      --user NAME      also test a real login as NAME (password is asked for)
      --no-logout      with --user: stay logged in afterwards
      --dump DIR       save every received page in DIR (to compare firmware;
                       pages can contain your user name, so do not publish them)
      --profile FILE   use this portal profile (JSON, as copied from ZWUAL
                       Settings → Portal → Copy); "-" reads it from stdin,
                       e.g.  pbpaste | zwual-probe https://fw/ --profile -
      --print-profile  print the profile as JSON at the end, to paste into
                       ZWUAL Settings → Portal → Paste

    With --user the probe asks whether the login should have succeeded, adds
    matching rules to the profile and prints it. Run it once with the right and
    once with a wrong password, passing the printed profile on with --profile.
    """)
    exit(1)
}

var args = Array(CommandLine.arguments.dropFirst())
var user: String?
var logoutAfter = true
var urlArg: String?
var dumpDir: URL?
var profile = PortalProfile.default
var printProfile = false
while !args.isEmpty {
    let a = args.removeFirst()
    switch a {
    case "--user":
        if args.isEmpty { usage() }
        user = args.removeFirst()
    case "--no-logout": logoutAfter = false
    case "--dump":
        if args.isEmpty { usage() }
        let dir = URL(fileURLWithPath: args.removeFirst(), isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        dumpDir = dir
    case "--profile":
        if args.isEmpty { usage() }
        let path = args.removeFirst()
        let text: String?
        if path == "-" {
            text = String(data: FileHandle.standardInput.readDataToEndOfFile(), encoding: .utf8)
        } else {
            text = try? String(contentsOfFile: path, encoding: .utf8)
        }
        guard let text else { print("cannot read profile \(path)"); exit(1) }
        do { profile = try PortalProfile.fromJSON(text) } catch {
            print("profile \(path) is not valid JSON: \(error.localizedDescription)"); exit(1)
        }
    case "--print-profile": printProfile = true
    case "-h", "--help": usage()
    default:            if urlArg == nil, !a.hasPrefix("-") { urlArg = a } else { usage() }
    }
}
guard let urlArg, let loginURL = URL(string: urlArg), loginURL.scheme != nil, loginURL.host != nil
else { usage() }

// MARK: - Output helpers

/// Rules that would match this answer, as candidates to copy into Settings.
/// Status and final page are always shown; texts only when the page has a clear message.
func candidateRules(_ f: Fetched) -> [String] {
    var rules = ["status:\(f.status)"]
    if let url = f.url {
        let page = url.lastPathComponent
        if !page.isEmpty, page != "/" { rules.append("url:\(page)") }
        if let code = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name.lowercased() == "error_num" })?.value {
            rules.append("url:error_num=\(code)")
        }
    }
    if let msg = CaptivePortalService.redFontText(in: f.body) { rules.append("text:\(msg)") }
    if let title = firstGroup(#"<title>([^<]*)</title>"#, f.body), title.count <= 60 { rules.append("text:\(title)") }
    let trimmed = f.body.trimmingCharacters(in: .whitespacesAndNewlines)
    if !trimmed.isEmpty, trimmed.count <= 60, !trimmed.contains("<") { rules.append("text:\(trimmed)") }
    return rules
}

// MARK: - Learning rules from a test login

/// Rules that recognise a *failed* answer. Only signals that cannot also appear in a
/// successful answer: an error status, a non-zero `error_num`, the page's error
/// message, or a short plain-text body (keepalive answers such as `-1`).
func failureSignals(_ f: Fetched) -> [String] {
    var rules: [String] = []
    if f.status >= 400 { rules.append("status:\(f.status)") }
    if let url = f.url, let code = URLComponents(url: url, resolvingAgainstBaseURL: false)?
        .queryItems?.first(where: { $0.name.lowercased() == "error_num" })?.value, code != "0" {
        rules.append("url:error_num=\(code)")
    }
    if let msg = CaptivePortalService.redFontText(in: f.body) { rules.append(msg) }
    let trimmed = f.body.trimmingCharacters(in: .whitespacesAndNewlines)
    if !trimmed.isEmpty, trimmed.count <= 60, !trimmed.contains("<") { rules.append(trimmed) }
    return rules
}

/// Rules that recognise a *successful* answer: its final page, title or message, but
/// only those that do not also match one of `others` (answers without a session).
/// Plain-text bodies are left out, because they often hold a changing value
/// (remaining time), and a success rule that stops matching would break logins.
/// The final page only counts when it differs from the `requested` one (a redirect).
func successSignals(_ f: Fetched, requested: URL, notMatching others: [Fetched]) -> [String] {
    var rules: [String] = []
    if let page = f.url?.lastPathComponent, !page.isEmpty, page != "/",
       page.lowercased() != requested.lastPathComponent.lowercased() {
        rules.append("url:\(page)")
    }
    if let title = firstGroup(#"<title>([^<]*)</title>"#, f.body), title.count <= 60 { rules.append(title) }
    if let msg = CaptivePortalService.redFontText(in: f.body) { rules.append(msg) }
    return rules.filter { rule in
        guard let r = ResponseRule(rule) else { return false }
        return !others.contains { r.matches(probed($0)) }
    }
}

/// Adds `rules` to the list, unless a rule in the list already recognises `answer`.
func learn(_ rules: [String], from answer: Fetched,
           into keyPath: WritableKeyPath<PortalProfile, [String]>, name: String) {
    if let known = ResponseRule.firstMatch(in: profile[keyPath: keyPath], for: probed(answer)) {
        line("known", "\(name) already has \"\(known)\"")
        return
    }
    guard !rules.isEmpty else {
        line("not found", "\(name): nothing in this answer that is safe to use as a rule")
        return
    }
    let new = rules.filter { r in !profile[keyPath: keyPath].contains { $0.caseInsensitiveCompare(r) == .orderedSame } }
    guard !new.isEmpty else { return }
    profile[keyPath: keyPath].append(contentsOf: new)
    learned = true
    line("added", "\(name): " + new.map { "\"\($0)\"" }.joined(separator: ", "))
}

/// Asks a yes/no question on the terminal (not stdin, which may hold the profile).
/// Nil when there is no terminal or no clear answer.
func ask(_ question: String) -> Bool? {
    guard let tty = fopen("/dev/tty", "r+") else { return nil }
    defer { fclose(tty) }
    fputs("  \(question) [y/n] ", tty)
    fflush(tty)
    var buffer = [CChar](repeating: 0, count: 64)
    guard fgets(&buffer, Int32(buffer.count), tty) != nil else { return nil }
    switch String(cString: buffer).trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
    case "y", "yes", "j", "ja": return true
    case "n", "no", "nee":      return false
    default:                    return nil
    }
}

var learned = false

/// The input fields of the page's login form (the form with a password field).
struct LoginForm { var action: String?; var userField: String?; var passwordField: String?; var hidden: [String] }

func loginForm(in html: String) -> LoginForm? {
    guard let re = try? NSRegularExpression(pattern: #"<form\b([^>]*)>(.*?)</form>"#,
                                            options: [.caseInsensitive, .dotMatchesLineSeparators])
    else { return nil }
    for m in re.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
        guard let attrs = Range(m.range(at: 1), in: html).map({ String(html[$0]) }),
              let inner = Range(m.range(at: 2), in: html).map({ String(html[$0]) }) else { continue }
        var form = LoginForm(action: attribute("action", in: attrs), userField: nil, passwordField: nil, hidden: [])
        for tag in allMatches(#"<input\b[^>]*>"#, inner) {
            guard let name = attribute("name", in: tag) else { continue }
            switch (attribute("type", in: tag) ?? "text").lowercased() {
            case "password":               if form.passwordField == nil { form.passwordField = name }
            case "text", "email":          if form.userField == nil { form.userField = name }
            case "hidden":                 form.hidden.append("\(name)=\(attribute("value", in: tag) ?? "")")
            default:                       break
            }
        }
        if form.passwordField != nil { return form }
    }
    return nil
}

func attribute(_ name: String, in tag: String) -> String? {
    firstGroup(#"\b"# + name + #"\s*=\s*["']([^"']*)["']"#, tag)
}

func allMatches(_ pattern: String, _ text: String) -> [String] {
    guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return [] }
    return re.matches(in: text, range: NSRange(text.startIndex..., in: text))
        .compactMap { Range($0.range, in: text).map { String(text[$0]) } }
}

/// The login body with the field names that carry `{username}` / `{password}`
/// renamed to the form's own; other fields stay as they are.
func loginBody(_ body: String, renamingTo form: LoginForm) -> String {
    body.split(separator: "&", omittingEmptySubsequences: false).map { pair -> String in
        let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2 else { return String(pair) }
        if parts[1] == "{username}", let f = form.userField { return "\(f)={username}" }
        if parts[1] == "{password}", let f = form.passwordField { return "\(f)={password}" }
        return String(pair)
    }.joined(separator: "&")
}

func matched(_ rules: [String], _ f: Fetched) -> String? {
    ResponseRule.firstMatch(in: rules, for: ProbedResponse(finalURL: f.url, statusCode: f.status, body: f.body))?.description
}

func probed(_ f: Fetched) -> ProbedResponse { ProbedResponse(finalURL: f.url, statusCode: f.status, body: f.body) }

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
    if CaptivePortalService.containsLoginForm(html) { parts.append("login form") }
    if let msg = CaptivePortalService.redFontText(in: html) { parts.append("message \"\(msg)\"") }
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

func printResponse(_ f: Fetched) {
    for (code, url) in delegate.redirects { line("redirect", "\(code) → \(url.absoluteString)") }
    line("final", "\(f.status)  \(f.url?.absoluteString ?? "?")")
    line("page", describe(f.body, url: f.url))
    line("rules", candidateRules(f).joined(separator: "   "))
}

/// Prints which of the profile's rules matched, if the profile has rules for this step.
func printMatches(_ pairs: [(String, [String])], _ f: Fetched) {
    for (name, rules) in pairs where !rules.isEmpty {
        line(name, matched(rules, f).map { "matches \"\($0)\"" } ?? "no rule matches")
    }
}

// MARK: - Probe

print("zwual-probe — \(loginURL.absoluteString)")
print(profile.isDefault ? "profile: built-in defaults" : "profile: custom")
for bad in profile.invalidRules { print("  WARNING: rule \"\(bad)\" is not valid and is ignored") }
var exitCode: Int32 = 0

// 1. Login page
heading("1. Login page (GET)")
guard let page = await fetch(URLRequest(url: loginURL), name: "login-page") else { exit(1) }
printResponse(page)
guard let pageResponse = HTTPURLResponse(url: page.url ?? loginURL, statusCode: page.status,
                                         httpVersion: nil, headerFields: nil)
else { exit(1) }
let gwAddr = CaptivePortalService.extractGwAddr(from: pageResponse, fallback: loginURL)
let mpIdx  = CaptivePortalService.extractQueryParam("mp_idx", from: pageResponse) ?? "0"
let gwFromRedirect = CaptivePortalService.extractQueryParam("gw_addr", from: pageResponse) != nil
line("gw_addr", "\(gwAddr.absoluteString)  (\(gwFromRedirect ? "from redirect" : "derived from the URL"))")
line("mp_idx", mpIdx)
guard let postURL      = profile.loginURL(gwAddr: gwAddr, mpIdx: mpIdx),
      let keepAlive    = profile.keepAliveURL(gwAddr: gwAddr, mpIdx: mpIdx)
else { print("  the profile's login or keepalive URL is not valid"); exit(1) }
line("login URL", postURL.absoluteString)
line("keepalive", keepAlive.absoluteString)
line("logout URL", profile.logoutURL(gwAddr: gwAddr, mpIdx: mpIdx)?.absoluteString ?? "(none)")
line("login body", profile.loginBody)
if let form = loginForm(in: page.body) {
    line("form fields", "user \"\(form.userField ?? "?")\", password \"\(form.passwordField ?? "?")\"")
    if let action = form.action { line("form action", action) }
    if !form.hidden.isEmpty { line("hidden", form.hidden.joined(separator: "  ") + "  (add to the login body if needed)") }
    let body = loginBody(profile.loginBody, renamingTo: form)
    if body != profile.loginBody {
        profile.loginBody = body
        learned = true
        line("changed", "login body → \(body)  (field names of the login form)")
    }
}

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
/// Answers without a session; a success rule must not match any of them.
var withoutSession: [Fetched] = [page]
var keepAliveWithoutSession: Fetched?
print("  login URL (\(postURL.lastPathComponent))")
if let f = await fetch(URLRequest(url: postURL), name: "weblogin-get") {
    printResponse(f)
    withoutSession.append(f)
}
print("  keepalive (\(keepAlive.lastPathComponent))")
if let f = await fetch(URLRequest(url: keepAlive), name: "keepalive-no-session") {
    keepAliveWithoutSession = f
    withoutSession.append(f)
    line("final", "\(f.status)  \(f.url?.absoluteString ?? "?")")
    line("body", snippet(f.body))
    line("rules", candidateRules(f).joined(separator: "   ") + "   ← candidates for \"session expired\"")
    printMatches([("expired rule", profile.sessionExpired), ("active rule", profile.sessionActive)], f)
    let expired = CaptivePortalService.isSessionExpired(probed(f), keepAliveURL: keepAlive, profile: profile)
    line("app sees", expired
         ? "session expired (correct: there is no session)"
         : "session ACTIVE — the app could not detect an expired session on this firmware")
}

// 4. Real login
if let user {
    heading("4. Login as \"\(user)\" (POST \(postURL.lastPathComponent))")
    print("  tip: type a wrong password once to see the answer for a failed login")
    guard let pw = getpass("  Password: ").map({ String(cString: $0) }), !pw.isEmpty else {
        print("  no password given, skipped"); exit(exitCode)
    }
    let req = CaptivePortalService.makeLoginRequest(url: postURL, username: user, password: pw,
                                             mpIdx: mpIdx, referer: loginURL.absoluteString,
                                             profile: profile)
    guard let f = await fetch(req, name: "login-post") else { exit(1) }
    printResponse(f)
    printMatches([("failure rule", profile.loginFailure), ("success rule", profile.loginSuccess)], f)
    let verdict = CaptivePortalService.evaluateLogin(probed(f), profile: profile)
    switch verdict {
    case .rejected(let msg): line("app verdict", "REJECTED — \(msg)")
    case .success:           line("app verdict", "SUCCESS — the app would show \"connected\"")
    }

    // Only the user knows whether this login should have worked (right or wrong
    // password); that decides into which list the signals of this answer go.
    let expected = ask("Should this login have succeeded (right password)?")
    let loggedIn: Bool
    switch expected {
    case false?:
        learn(failureSignals(f), from: f, into: \.loginFailure, name: "loginFailure")
        if verdict == .success { line("note", "the app judged this as success; check the added failure rules") }
        loggedIn = false
    case true?:
        learn(successSignals(f, requested: postURL, notMatching: withoutSession), from: f, into: \.loginSuccess, name: "loginSuccess")
        if case .rejected = verdict, profile.loginSuccess.isEmpty {
            line("note", "no rule found that tells this answer from a page without a session")
        }
        loggedIn = true
    case nil:
        loggedIn = verdict == .success
    }
    if learned {
        let now = CaptivePortalService.evaluateLogin(probed(f), profile: profile)
        line("new verdict", now == .success ? "SUCCESS" : "REJECTED")
    }
    exitCode = loggedIn ? 0 : 2

    if loggedIn {
        var keepAliveActive: Fetched?
        if let k = await fetch(URLRequest(url: keepAlive), name: "keepalive-after-login") {
            keepAliveActive = k
            line("keepalive", "\(k.status)  \(snippet(k.body))")
            line("rules", candidateRules(k).joined(separator: "   ") + "   ← candidates for \"session active\"")
            printMatches([("expired rule", profile.sessionExpired), ("active rule", profile.sessionActive)], k)
            if expected == true {
                // The keepalive without a session (step 3) is the "expired" answer:
                // learn what it has that this one has not, and vice versa.
                if let gone = keepAliveWithoutSession {
                    learn(failureSignals(gone).filter { r in !(ResponseRule(r)?.matches(probed(k)) ?? true) },
                          from: gone, into: \.sessionExpired, name: "sessionExpired")
                    learn(successSignals(k, requested: keepAlive, notMatching: [gone]),
                          from: k, into: \.sessionActive, name: "sessionActive")
                }
            }
            line("app sees", CaptivePortalService.isSessionExpired(probed(k), keepAliveURL: keepAlive, profile: profile)
                 ? "session EXPIRED — the app would disconnect after 30 s"
                 : "session active (correct)")
        }
        if logoutAfter {
            if let out = CaptivePortalService.makeLogoutRequest(gwAddr: gwAddr, mpIdx: mpIdx, profile: profile, timeout: 10),
               let o = await fetch(out, name: "logout") {
                printResponse(o)
                printMatches([("failure rule", profile.logoutFailure), ("success rule", profile.logoutSuccess)], o)
                // Is the session really gone? That decides whether this answer means success.
                var gone: Bool?
                if let k = await fetch(URLRequest(url: keepAlive), name: "keepalive-after-logout") {
                    gone = CaptivePortalService.isSessionExpired(probed(k), keepAliveURL: keepAlive, profile: profile)
                    line("keepalive", "\(k.status)  \(snippet(k.body))")
                    line("app sees", gone == true
                         ? "session expired (correct: logged out)"
                         : "session still ACTIVE — the logout did not work")
                }
                if expected == true, gone == true {
                    learn(successSignals(o, requested: out.url ?? postURL,
                                         notMatching: [f] + (keepAliveActive.map { [$0] } ?? [])),
                          from: o, into: \.logoutSuccess, name: "logoutSuccess")
                }
                switch CaptivePortalService.evaluateLogout(probed(o), profile: profile) {
                case .success:          line("app verdict", "logout confirmed by a success rule")
                case .unknown:          line("app verdict", "logout assumed OK (no logout rules decide)")
                case .failed(let msg):  line("app verdict", "LOGOUT FAILED — \(msg)"); exitCode = 3
                }
            }
        } else {
            line("logout", "skipped (--no-logout)")
        }
    }
} else {
    heading("4. Login")
    print("  skipped — add --user NAME to test a real login")
}
if printProfile || learned {
    heading("Profile (paste into ZWUAL Settings → Portal → Paste)")
    print(profile.json)
}
print("")
exit(exitCode)

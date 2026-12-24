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

let options  = ProbeOptions.parse(Array(CommandLine.arguments.dropFirst()))
let loginURL = options.loginURL
let learner  = RuleLearner(profile: options.profile)
let probe    = ProbeSession(dumpDir: options.dumpDir)

// MARK: - Probe

print("zwual-probe — \(loginURL.absoluteString)")
print(learner.profile.isDefault ? "profile: built-in defaults" : "profile: custom")
for bad in learner.profile.invalidRules { print("  WARNING: rule \"\(bad)\" is not valid and is ignored") }
var exitCode: Int32 = 0

// 1. Login page
heading("1. Login page (GET)")
guard let page = await probe.fetch(URLRequest(url: loginURL), name: "login-page") else { exit(1) }
printResponse(page, redirects: probe.delegate.redirects)
guard let pageResponse = HTTPURLResponse(url: page.url ?? loginURL, statusCode: page.status,
                                         httpVersion: nil, headerFields: nil)
else { exit(1) }
let gwAddr = CaptivePortalService.extractGwAddr(from: pageResponse, fallback: loginURL)
let mpIdx  = CaptivePortalService.extractQueryParam("mp_idx", from: pageResponse) ?? "0"
let gwFromRedirect = CaptivePortalService.extractQueryParam("gw_addr", from: pageResponse) != nil
line("gw_addr", "\(gwAddr.absoluteString)  (\(gwFromRedirect ? "from redirect" : "derived from the URL"))")
line("mp_idx", mpIdx)
guard let postURL      = learner.profile.loginURL(gwAddr: gwAddr, mpIdx: mpIdx),
      let keepAlive    = learner.profile.keepAliveURL(gwAddr: gwAddr, mpIdx: mpIdx)
else { print("  the profile's login or keepalive URL is not valid"); exit(1) }
line("login URL", postURL.absoluteString)
let downgrade = CaptivePortalService.isDowngrade(loginURL: loginURL, postURL: postURL, profile: learner.profile)
if downgrade { line("WARNING", "HTTPS page, but the password would go over HTTP: the app REFUSES to log in") }
line("keepalive", keepAlive.absoluteString)
line("logout URL", learner.profile.logoutURL(gwAddr: gwAddr, mpIdx: mpIdx)?.absoluteString ?? "(none)")
line("login body", learner.profile.loginBody)
if let form = loginForm(in: page.body) {
    line("form fields", "user \"\(form.userField ?? "?")\", password \"\(form.passwordField ?? "?")\"")
    if let action = form.action { line("form action", action) }
    if !form.hidden.isEmpty { line("hidden", form.hidden.joined(separator: "  ") + "  (add to the login body if needed)") }
    let body = loginBody(learner.profile.loginBody, renamingTo: form)
    if body != learner.profile.loginBody {
        learner.profile.loginBody = body
        learner.learned = true
        line("changed", "login body → \(body)  (field names of the login form)")
    }
}

// 2. Certificates
heading("2. Certificates")
printCertificates(probe.delegate.certs)

// 3. Endpoints without a session
heading("3. Endpoints, not logged in (GET)")
/// Answers without a session; a success rule must not match any of them.
var withoutSession: [Fetched] = [page]
var keepAliveWithoutSession: Fetched?
print("  login URL (\(postURL.lastPathComponent))")
if let f = await probe.fetch(URLRequest(url: postURL), name: "weblogin-get") {
    printResponse(f, redirects: probe.delegate.redirects)
    withoutSession.append(f)
}
print("  keepalive (\(keepAlive.lastPathComponent))")
if let f = await probe.fetch(URLRequest(url: keepAlive), name: "keepalive-no-session") {
    keepAliveWithoutSession = f
    withoutSession.append(f)
    line("final", "\(f.status)  \(f.url?.absoluteString ?? "?")")
    line("body", snippet(f.body))
    line("rules", candidateRules(f).joined(separator: "   ") + "   ← candidates for \"session expired\"")
    printMatches([("expired rule", learner.profile.sessionExpired), ("active rule", learner.profile.sessionActive)], f)
    let expired = CaptivePortalService.isSessionExpired(probed(f), keepAliveURL: keepAlive, profile: learner.profile)
    line("app sees", expired
         ? "session expired (correct: there is no session)"
         : "session ACTIVE — the app could not detect an expired session on this firmware")
}

// 4. Real login
if let user = options.user, !downgrade {
    heading("4. Login as \"\(user)\" (POST \(postURL.lastPathComponent))")
    print("  tip: type a wrong password once to see the answer for a failed login")
    guard let pw = getpass("  Password: ").map({ String(cString: $0) }), !pw.isEmpty else {
        print("  no password given, skipped"); exit(exitCode)
    }
    let req = CaptivePortalService.makeLoginRequest(url: postURL, username: user, password: pw,
                                             mpIdx: mpIdx, referer: loginURL.absoluteString,
                                             profile: learner.profile)
    guard let f = await probe.fetch(req, name: "login-post") else { exit(1) }
    printResponse(f, redirects: probe.delegate.redirects)
    printMatches([("failure rule", learner.profile.loginFailure), ("success rule", learner.profile.loginSuccess)], f)
    let verdict = CaptivePortalService.evaluateLogin(probed(f), profile: learner.profile)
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
        learner.learn(failureSignals(f), from: f, into: \.loginFailure, name: "loginFailure")
        if verdict == .success { line("note", "the app judged this as success; check the added failure rules") }
        loggedIn = false
    case true?:
        learner.learn(successSignals(f, requested: postURL, notMatching: withoutSession), from: f, into: \.loginSuccess, name: "loginSuccess")
        if case .rejected = verdict, learner.profile.loginSuccess.isEmpty {
            line("note", "no rule found that tells this answer from a page without a session")
        }
        loggedIn = true
    case nil:
        loggedIn = verdict == .success
    }
    if learner.learned {
        let now = CaptivePortalService.evaluateLogin(probed(f), profile: learner.profile)
        line("new verdict", now == .success ? "SUCCESS" : "REJECTED")
    }
    exitCode = loggedIn ? 0 : 2

    if loggedIn {
        var keepAliveActive: Fetched?
        if let k = await probe.fetch(URLRequest(url: keepAlive), name: "keepalive-after-login") {
            keepAliveActive = k
            line("keepalive", "\(k.status)  \(snippet(k.body))")
            line("rules", candidateRules(k).joined(separator: "   ") + "   ← candidates for \"session active\"")
            printMatches([("expired rule", learner.profile.sessionExpired), ("active rule", learner.profile.sessionActive)], k)
            if expected == true {
                // The keepalive without a session (step 3) is the "expired" answer:
                // learn what it has that this one has not, and vice versa.
                if let gone = keepAliveWithoutSession {
                    learner.learn(failureSignals(gone).filter { r in !(ResponseRule(r)?.matches(probed(k)) ?? true) },
                          from: gone, into: \.sessionExpired, name: "sessionExpired")
                    learner.learn(successSignals(k, requested: keepAlive, notMatching: [gone]),
                          from: k, into: \.sessionActive, name: "sessionActive")
                }
            }
            line("app sees", CaptivePortalService.isSessionExpired(probed(k), keepAliveURL: keepAlive, profile: learner.profile)
                 ? "session EXPIRED — the app would disconnect after 30 s"
                 : "session active (correct)")
        }
        if options.logoutAfter {
            if let out = CaptivePortalService.makeLogoutRequest(gwAddr: gwAddr, mpIdx: mpIdx, profile: learner.profile, timeout: 10),
               let o = await probe.fetch(out, name: "logout") {
                printResponse(o, redirects: probe.delegate.redirects)
                printMatches([("failure rule", learner.profile.logoutFailure), ("success rule", learner.profile.logoutSuccess)], o)
                // Is the session really gone? That decides whether this answer means success.
                var gone: Bool?
                if let k = await probe.fetch(URLRequest(url: keepAlive), name: "keepalive-after-logout") {
                    gone = CaptivePortalService.isSessionExpired(probed(k), keepAliveURL: keepAlive, profile: learner.profile)
                    line("keepalive", "\(k.status)  \(snippet(k.body))")
                    line("app sees", gone == true
                         ? "session expired (correct: logged out)"
                         : "session still ACTIVE — the logout did not work")
                }
                if expected == true, gone == true {
                    learner.learn(successSignals(o, requested: out.url ?? postURL,
                                         notMatching: [f] + (keepAliveActive.map { [$0] } ?? [])),
                          from: o, into: \.logoutSuccess, name: "logoutSuccess")
                }
                switch CaptivePortalService.evaluateLogout(probed(o), profile: learner.profile) {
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
    print(downgrade ? "  skipped — the password would be sent unencrypted"
                    : "  skipped — add --user NAME to test a real login")
}
if options.printProfile || learner.learned {
    heading("Profile (paste into ZWUAL Settings → Portal → Paste)")
    print(learner.profile.json)
}
print("")
exit(exitCode)

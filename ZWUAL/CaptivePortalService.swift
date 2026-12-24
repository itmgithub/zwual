import Foundation
import Combine

/// Owns the connection state and runs login, keepalive and logout. The network steps,
/// requests and verdicts are in the `CaptivePortalService+….swift` extensions; only this
/// file changes the state.
final class CaptivePortalService: ObservableObject {
    @Published private(set) var state: ConnectionState = .disconnected
    @Published private(set) var lastError: String?
    /// Set when the last login failed because the server's certificate is not trusted.
    @Published private(set) var untrustedCertificate: CertificateInfo?
    /// Set when the firewall rejected the login (wrong password, locked out, quota, …).
    @Published private(set) var loginError: String?

    /// Main thread only: background work gets the session it started with.
    private var urlSession: URLSession
    let trustDelegate = CertificateTrustDelegate()

    // Session state. Only read and written on the main thread: `login()` and
    // `logout()` are called there, and the login task writes through `ifCurrent`.
    private var loginTask: Task<Void, Never>?
    private var keepAliveTask: Task<Void, Never>?
    /// Counts logins and logouts. A login task that is overtaken by a logout or a newer
    /// login (for example a click while connecting) must not change the state anymore.
    private var attempt = 0
    // Found on the login page; the logout request needs them.
    private var gwAddr: URL?
    private var mpIdx: String = "0"
    /// The portal profile of the current session, read at login, so a change in
    /// Settings does not change the URLs of a session that is already running.
    private var profile = PortalProfile.default

    private let keepAliveInterval: TimeInterval

    /// The parameters are only there for tests and the screenshot tool.
    init(configuration: URLSessionConfiguration = CaptivePortalService.sessionConfiguration,
         keepAliveInterval: TimeInterval = 30) {
        self.keepAliveInterval = keepAliveInterval
        urlSession = URLSession(configuration: configuration, delegate: trustDelegate, delegateQueue: nil)
    }

    /// Makes later requests set up new connections, so certificates are judged again.
    /// `flush()` and `reset()` are not enough: they keep approved TLS sessions. The old
    /// session is not invalidated, because running work may still start a request on it.
    func renewSession() {
        urlSession = URLSession(configuration: urlSession.configuration, delegate: trustDelegate, delegateQueue: nil)
    }

    // MARK: - Login

    /// Starts a login in the background. Call on the main thread. A logout, or a new
    /// login, cancels it and discards its result.
    func login() {
        dispatchPrecondition(condition: .onQueue(.main))
        loginTask?.cancel()
        attempt += 1
        let attempt = attempt
        state = .connecting
        lastError = nil
        untrustedCertificate = nil
        loginError = nil
        let session = urlSession
        loginTask = Task.detached { [weak self] in
            await self?.performLogin(attempt: attempt, session: session)
        }
    }

    // MARK: - Login results (reported by `performLogin`)

    /// Stores what the logout request needs. Returns false when `attempt` was overtaken.
    func beginSession(gwAddr: URL, mpIdx: String, profile: PortalProfile, attempt: Int) async -> Bool {
        await ifCurrent(attempt) {
            self.gwAddr  = gwAddr
            self.mpIdx   = mpIdx
            self.profile = profile
        }
    }

    func loginSucceeded(keepAliveURL: URL, profile: PortalProfile, attempt: Int) async {
        await ifCurrent(attempt) {
            self.state = .connected
            self.lastError = nil
            // Step 3: keep the session alive via {gw_addr}/access.cgi?callback=getTimes
            self.startKeepAlive(url: keepAliveURL, profile: profile, attempt: attempt)
        }
    }

    /// The firewall said no: back to "not connected", and show the reason in Settings.
    func loginRejected(_ message: String, attempt: Int) async {
        await ifCurrent(attempt) {
            self.gwAddr = nil
            self.mpIdx  = "0"
            self.loginError = message
            self.state = .disconnected
            self.lastError = message
        }
    }

    func certificateRejected(_ cert: CertificateInfo, attempt: Int) async {
        await ifCurrent(attempt) {
            self.untrustedCertificate = cert
            self.state = .failed
            self.lastError = String(localized: "The certificate of \(cert.host) is not trusted. Review and accept it in Settings.")
        }
    }

    /// Clears the firewall's last rejection, for example after new credentials are saved.
    func clearLoginError() {
        loginError = nil
    }

    /// Accept this exact certificate for its host from now on.
    func acceptCertificate(_ cert: CertificateInfo) {
        CertificateTrustStore.accept(cert)
        if untrustedCertificate == cert { untrustedCertificate = nil }
    }

    // MARK: - Logout

    /// True while there is a firewall session that a logout request should end.
    var hasActiveSession: Bool { gwAddr != nil }
    /// The firewall of that session.
    var activeHost: String? { gwAddr?.host?.lowercased() }

    /// Ends the session. Call on the main thread. Local state is reset at once; the
    /// logout request runs in the background. The returned task finishes when that
    /// request is done (or timed out), so callers such as app termination can wait for it.
    @discardableResult
    func logout(timeout: TimeInterval = 8) -> Task<Void, Never> {
        dispatchPrecondition(condition: .onQueue(.main))
        attempt += 1   // a login still running drops its result
        let attempt = attempt
        loginTask?.cancel()
        loginTask = nil
        keepAliveTask?.cancel()
        keepAliveTask = nil

        // The firewall identifies the session by its cookie. The request takes the
        // cookies along and the store is emptied now, so this logout cannot touch the
        // cookies of a login that starts before the firewall has answered.
        let request = gwAddr.flatMap {
            Self.makeLogoutRequest(gwAddr: $0, mpIdx: mpIdx, profile: profile, timeout: timeout)
        }.map(Self.takingCookiesAlong)
        Self.clearCookies()
        let profile = profile
        let session = urlSession

        gwAddr = nil
        mpIdx = "0"
        state = .disconnected   // the icon turns white at once
        lastError = nil

        return Task.detached { [weak self] in
            let outcome = await Self.sendLogout(request, session: session, profile: profile)
            // A login that was cancelled just now may still have stored a cookie.
            await self?.ifCurrent(attempt) { Self.clearCookies() }
            if case .failed(let message) = outcome {
                // Only the user's own logout rules can say "failed". Gray icon: the
                // firewall may still let traffic through; a click logs in again.
                await self?.setState(.failed, error: message, ifCurrent: attempt)
            }
        }
    }

    // MARK: - Keepalive

    /// Called on the main thread, from `ifCurrent`.
    private func startKeepAlive(url: URL, profile: PortalProfile, attempt: Int) {
        keepAliveTask?.cancel()
        let interval = keepAliveInterval
        let session = urlSession
        keepAliveTask = Task.detached { [weak self] in
            await self?.runKeepAlive(url: url, profile: profile, session: session, every: interval, attempt: attempt)
        }
    }

    // MARK: - State helpers

    /// Runs `update` on the main thread, unless a logout or a newer login started after
    /// login `attempt`. Returns whether it ran.
    @discardableResult
    private func ifCurrent(_ attempt: Int, _ update: @escaping () -> Void) async -> Bool {
        await MainActor.run {
            guard attempt == self.attempt else { return false }
            update()
            return true
        }
    }

    func setState(_ newState: ConnectionState, error: String?, ifCurrent attempt: Int) async {
        await ifCurrent(attempt) {
            self.state = newState
            self.lastError = error
        }
    }
}

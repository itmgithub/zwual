import SwiftUI
import AppKit

struct PreferencesView: View {
    @EnvironmentObject private var service: CaptivePortalService
    var onClose: (() -> Void)? = nil

    @State private var loginURL    = UserDefaults.standard.string(forKey: DefaultsKey.loginURL) ?? ""
    @State private var username    = UserDefaults.standard.string(forKey: DefaultsKey.username) ?? ""
    // The stored password is never loaded into the form: it can only be replaced.
    // An empty field means "keep the stored password".
    @State private var password    = ""
    private let hasStoredPassword  = KeychainHelper.hasPassword(forKey: KeychainKey.password)
    @State private var showPassword = false
    @State private var status: Status = .idle
    @State private var certStatus: CaptivePortalService.CertificateStatus?
    @State private var checkingCert = false
    @State private var tab: Tab = .account
    @State private var portal = PortalDraft(PortalProfile.load())
    @State private var portalNotice: String?
    // The Portal tab is for administrators: hidden until the shield is clicked 7 times.
    @State private var showPortal = UserDefaults.standard.bool(forKey: DefaultsKey.showPortalSettings)
    @State private var shieldClicks = 0
    @State private var lastShieldClick = Date.distantPast

    private enum Status { case idle, saved, error(String) }
    private enum Tab: Hashable { case account, portal }

    private var canSave: Bool {
        !loginURL.isEmpty && !username.isEmpty && (!password.isEmpty || hasStoredPassword)
    }

    private var passwordPrompt: LocalizedStringKey {
        hasStoredPassword ? "Saved — type to change" : "password"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "shield.fill")
                    .foregroundColor(.orange)
                    .font(.title2)
                    .contentShape(Rectangle())
                    .onTapGesture { shieldClicked() }
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: "ZWUAL")
                        .font(.headline)
                    Text("Zero Web User Agent — Login")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            // Tooltip over the whole header (shield and name), gaps included.
            .contentShape(Rectangle())
            .help(showPortal
                  ? LocalizedStringKey("Click the shield 7 times to hide the advanced settings")
                  : LocalizedStringKey("Click the shield 7 times to show the advanced settings"))

            if showPortal {
                Picker(selection: $tab) {
                    Text("Account").tag(Tab.account)
                    Text("Portal").tag(Tab.portal)
                } label: { EmptyView() }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .frame(maxWidth: .infinity)
            } else {
                Divider()
            }

            if showPortal && tab == .portal {
                portalTab
            } else {
                accountTab
            }

            if let loginError = service.loginError {
                Label(loginError, systemImage: "exclamationmark.triangle.fill")
                    .foregroundColor(.red)
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if case .error(let msg) = status {
                Label(msg, systemImage: "exclamationmark.triangle.fill")
                    .foregroundColor(.red)
                    .font(.caption)
            }

            Divider()

            HStack {
                connectionBadge

                Spacer()

                Button("Cancel") { onClose?() }

                Button("Save") { save() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!canSave)
            }
        }
        .padding(20)
        .frame(width: 560)
        .onAppear { certStatus = initialCertStatus() }
        .onChange(of: loginURL) { _, _ in certStatus = initialCertStatus() }
        .onChange(of: service.untrustedCertificate) { _, cert in
            if let cert {
                certStatus = .untrusted(cert)
                tab = .account
            }
        }
    }

    // MARK: - Account tab

    private var accountTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    Text("Login URL:")
                        .gridColumnAlignment(.trailing)
                        .foregroundColor(.secondary)
                    TextField(String("https://192.168.1.1/user/login.html"), text: $loginURL)
                        .textFieldStyle(.roundedBorder)
                }
                GridRow {
                    Text("Username:")
                        .gridColumnAlignment(.trailing)
                        .foregroundColor(.secondary)
                    TextField("username", text: $username)
                        .textFieldStyle(.roundedBorder)
                }
                GridRow {
                    Text("Password:")
                        .gridColumnAlignment(.trailing)
                        .foregroundColor(.secondary)
                    HStack(spacing: 6) {
                        Group {
                            if showPassword {
                                TextField(passwordPrompt, text: $password)
                            } else {
                                SecureField(passwordPrompt, text: $password)
                            }
                        }
                        .textFieldStyle(.roundedBorder)
                        // Only reveals what is typed now; the stored password is never shown.
                        Button {
                            showPassword.toggle()
                        } label: {
                            Image(systemName: showPassword ? "eye.slash" : "eye")
                                .foregroundColor(.secondary)
                        }
                        .buttonStyle(.plain)
                        .opacity(password.isEmpty ? 0 : 1)
                        .disabled(password.isEmpty)
                    }
                }
                GridRow {
                    Text("Certificate:")
                        .foregroundColor(.secondary)
                    HStack(spacing: 8) {
                        Button("Check certificate") { checkCertificate() }
                            .disabled(loginURL.isEmpty || checkingCert)
                        certificateSummary
                            .font(.caption)
                        Spacer(minLength: 0)
                    }
                }
            }

            if case .untrusted(let cert)? = certStatus {
                untrustedCertificateBox(cert)
            }
        }
    }

    // MARK: - Portal tab

    private var portalTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Only change these if your firewall's portal works differently. Relative URLs are resolved against the gateway address found on the login page. In the URLs and bodies, {username}, {password} and {mp_idx} (the portal index) are filled in.")
                .font(.caption)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 8) {
                urlRow("Login (POST):", text: $portal.loginPath, placeholder: PortalProfile.default.loginPath)
                urlRow("Login body:", text: $portal.loginBody, placeholder: PortalProfile.default.loginBody)
                urlRow("Keepalive:", text: $portal.keepAlivePath, placeholder: PortalProfile.default.keepAlivePath)
                urlRow("Logout (POST):", text: $portal.logoutPath, placeholder: PortalProfile.default.logoutPath)
                urlRow("Logout body:", text: $portal.logoutBody, placeholder: PortalProfile.default.logoutBody)
            }

            Divider()

            Text("Recognition rules, one per line: status:401 (or 4xx), url:redirect.cgi (part of the final URL), or a text on the page. Your rules are checked first, and failure rules win; when no rule decides, ZWUAL's built-in detection is used. zwual-probe shows which rules fit your firewall.")
                .font(.caption)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 6) {
                GridRow {
                    Color.clear.frame(width: 1, height: 1)
                    Text("Succeeded when").font(.caption).foregroundColor(.secondary)
                    Text("Failed when").font(.caption).foregroundColor(.secondary)
                }
                ruleRow("Login:", success: $portal.loginSuccess, failure: $portal.loginFailure)
                ruleRow("Keepalive:", success: $portal.sessionActive, failure: $portal.sessionExpired)
                ruleRow("Logout:", success: $portal.logoutSuccess, failure: $portal.logoutFailure)
            }

            let invalid = portal.profile.invalidRules
            if !invalid.isEmpty {
                Label(String(localized: "Not a valid rule, ignored: \(invalid.joined(separator: ", "))"),
                      systemImage: "exclamationmark.triangle.fill")
                    .foregroundColor(.orange)
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                Button("Copy profile") { copyProfile() }
                    .help("Copies the portal settings as JSON, for zwual-probe --profile -")
                Button("Paste profile") { pasteProfile() }
                    .help("Replaces the portal settings with JSON from the clipboard, e.g. from zwual-probe --print-profile")
                Button("Restore defaults") {
                    portal = PortalDraft(.default)
                    portalNotice = nil
                }
                .disabled(portal.profile.isDefault)
                Spacer(minLength: 0)
                if let portalNotice {
                    Text(portalNotice)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
        }
    }

    private func urlRow(_ label: LocalizedStringKey, text: Binding<String>, placeholder: String) -> some View {
        GridRow {
            Text(label)
                .gridColumnAlignment(.trailing)
                .foregroundColor(.secondary)
            TextField(String(placeholder), text: text)
                .textFieldStyle(.roundedBorder)
                .font(.system(.body, design: .monospaced))
        }
    }

    private func ruleRow(_ label: LocalizedStringKey, success: Binding<String>, failure: Binding<String>) -> some View {
        GridRow {
            Text(label)
                .gridColumnAlignment(.trailing)
                .foregroundColor(.secondary)
                .padding(.top, 4)
            ruleEditor(success)
            ruleEditor(failure)
        }
    }

    private func ruleEditor(_ text: Binding<String>) -> some View {
        TextEditor(text: text)
            .font(.system(.caption, design: .monospaced))
            .scrollContentBackground(.hidden)
            .padding(4)
            .frame(height: 52)
            .background(Color(nsColor: .textBackgroundColor))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color(nsColor: .separatorColor)))
            .clipShape(RoundedRectangle(cornerRadius: 5))
    }

    /// Seven clicks on the shield, each within 1.5 s of the previous one, show or
    /// hide the Portal tab. The choice is remembered.
    private func shieldClicked() {
        let now = Date()
        shieldClicks = now.timeIntervalSince(lastShieldClick) < 1.5 ? shieldClicks + 1 : 1
        lastShieldClick = now
        guard shieldClicks >= 7 else { return }
        shieldClicks = 0
        showPortal.toggle()
        UserDefaults.standard.set(showPortal, forKey: DefaultsKey.showPortalSettings)
        tab = showPortal ? .portal : .account
    }

    private func copyProfile() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(portal.profile.json, forType: .string)
        portalNotice = String(localized: "Copied")
    }

    private func pasteProfile() {
        guard let text = NSPasteboard.general.string(forType: .string) else {
            portalNotice = String(localized: "The clipboard contains no text")
            return
        }
        do {
            portal = PortalDraft(try PortalProfile.fromJSON(text))
            portalNotice = String(localized: "Pasted — click Save to use it")
        } catch {
            portalNotice = String(localized: "The clipboard does not contain a valid profile")
        }
    }

    // MARK: - Certificate

    private var loginHost: String? {
        URL(string: loginURL)?.host?.lowercased()
    }

    private func initialCertStatus() -> CaptivePortalService.CertificateStatus? {
        if let cert = service.untrustedCertificate { return .untrusted(cert) }
        if let host = loginHost, CertificateTrustStore.acceptedFingerprint(forHost: host) != nil {
            return .accepted(nil)
        }
        return nil
    }

    @ViewBuilder
    private var certificateSummary: some View {
        if checkingCert {
            ProgressView().controlSize(.small)
        } else {
            switch certStatus {
            case .notTLS?:
                Label("HTTP — no certificate", systemImage: "info.circle")
                    .foregroundColor(.secondary)
            case .systemTrusted?:
                Label("Valid certificate", systemImage: "checkmark.seal.fill")
                    .foregroundColor(.green)
            case .accepted?:
                HStack(spacing: 6) {
                    Label("Accepted certificate", systemImage: "checkmark.shield.fill")
                        .foregroundColor(.green)
                    Button("Forget") { forgetCertificate() }
                        .buttonStyle(.link)
                }
            case .untrusted?:
                Label("Not trusted", systemImage: "exclamationmark.shield.fill")
                    .foregroundColor(.orange)
            case .failed(let msg)?:
                Text(msg)
                    .foregroundColor(.red)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            case nil:
                EmptyView()
            }
        }
    }

    private func untrustedCertificateBox(_ cert: CertificateInfo) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                Label {
                    Text("The certificate of \(cert.host) is not valid (for example self-signed). Only accept it if you are sure it is the certificate of your own firewall.")
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.shield.fill").foregroundColor(.orange)
                }
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 8, verticalSpacing: 4) {
                    GridRow {
                        Text("Subject:")
                            .foregroundColor(.secondary)
                        Text(verbatim: cert.subject)
                            .textSelection(.enabled)
                    }
                    GridRow {
                        Text(verbatim: "SHA-256:")
                            .foregroundColor(.secondary)
                        Text(verbatim: cert.fingerprint)
                            .font(.system(.caption2, design: .monospaced))
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                HStack {
                    Spacer()
                    Button("Accept certificate") {
                        service.acceptCertificate(cert)
                        certStatus = .accepted(cert)
                    }
                }
            }
            .font(.caption)
            .padding(4)
        }
    }

    private func checkCertificate() {
        checkingCert = true
        let url = loginURL
        Task {
            let result = await service.checkCertificate(urlString: url)
            await MainActor.run {
                certStatus = result
                checkingCert = false
            }
        }
    }

    private func forgetCertificate() {
        if let host = loginHost { service.forgetCertificate(host: host) }
        certStatus = nil
    }

    // MARK: - Status and saving

    @ViewBuilder
    private var connectionBadge: some View {
        switch service.state {
        case .disconnected:
            Label("Not connected", systemImage: "circle")
                .foregroundColor(.secondary).font(.caption)
        case .connecting:
            Label("Connecting…", systemImage: "circle.dotted")
                .foregroundColor(.orange).font(.caption)
        case .connected:
            Label("Connected", systemImage: "circle.fill")
                .foregroundColor(.red).font(.caption)
        case .failed:
            Label(service.lastError ?? String(localized: "Error"), systemImage: "xmark.circle.fill")
                .foregroundColor(.gray).font(.caption)
        }
    }

    private func save() {
        guard let _ = URL(string: loginURL) else {
            status = .error(String(localized: "The login URL is not valid"))
            return
        }
        let profile = portal.profile
        guard let gw = URL(string: "https://gateway"),
              profile.loginURL(gwAddr: gw, mpIdx: "0") != nil,
              profile.keepAliveURL(gwAddr: gw, mpIdx: "0") != nil
        else {
            showPortal = true
            tab = .portal
            status = .error(String(localized: "The login and keepalive URLs in Portal must not be empty"))
            return
        }
        guard profile.loginBodyHasPassword else {
            showPortal = true
            tab = .portal
            status = .error(String(localized: "The login body in Portal must contain {password}"))
            return
        }
        UserDefaults.standard.set(loginURL, forKey: DefaultsKey.loginURL)
        UserDefaults.standard.set(username, forKey: DefaultsKey.username)
        profile.save()   // used from the next login on
        if !password.isEmpty {
            KeychainHelper.save(password: password, forKey: KeychainKey.password)
        }
        service.clearLoginError()   // new credentials: the old rejection no longer applies
        status = .saved
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self.onClose?() }
    }
}

// MARK: - Portal draft

/// The portal profile as the form edits it: rules as one text per list, so typing a
/// new line is not undone by converting back and forth on every keystroke.
private struct PortalDraft {
    var loginPath: String
    var loginBody: String
    var keepAlivePath: String
    var logoutPath: String
    var logoutBody: String
    var loginSuccess: String
    var loginFailure: String
    var sessionActive: String
    var sessionExpired: String
    var logoutSuccess: String
    var logoutFailure: String

    init(_ profile: PortalProfile) {
        loginPath      = profile.loginPath
        loginBody      = profile.loginBody
        keepAlivePath  = profile.keepAlivePath
        logoutPath     = profile.logoutPath
        logoutBody     = profile.logoutBody
        loginSuccess   = profile.loginSuccess.joined(separator: "\n")
        loginFailure   = profile.loginFailure.joined(separator: "\n")
        sessionActive  = profile.sessionActive.joined(separator: "\n")
        sessionExpired = profile.sessionExpired.joined(separator: "\n")
        logoutSuccess  = profile.logoutSuccess.joined(separator: "\n")
        logoutFailure  = profile.logoutFailure.joined(separator: "\n")
    }

    var profile: PortalProfile {
        var result = PortalProfile()
        result.loginPath      = loginPath.trimmingCharacters(in: .whitespaces)
        result.loginBody      = loginBody.trimmingCharacters(in: .whitespaces)
        result.keepAlivePath  = keepAlivePath.trimmingCharacters(in: .whitespaces)
        result.logoutPath     = logoutPath.trimmingCharacters(in: .whitespaces)
        result.logoutBody     = logoutBody.trimmingCharacters(in: .whitespaces)
        result.loginSuccess   = Self.lines(loginSuccess)
        result.loginFailure   = Self.lines(loginFailure)
        result.sessionActive  = Self.lines(sessionActive)
        result.sessionExpired = Self.lines(sessionExpired)
        result.logoutSuccess  = Self.lines(logoutSuccess)
        result.logoutFailure  = Self.lines(logoutFailure)
        return result
    }

    /// Non-empty lines that are not comments (`#`).
    private static func lines(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
    }
}

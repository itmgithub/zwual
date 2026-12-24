import SwiftUI
import AppKit

struct PreferencesView: View {
    @EnvironmentObject private var service: CaptivePortalService
    var onClose: (() -> Void)? = nil
    var onThemeChange: (AppTheme) -> Void = { _ in }

    @State private var loginURL    = UserDefaults.standard.string(forKey: DefaultsKey.loginURL) ?? ""
    @State private var username    = UserDefaults.standard.string(forKey: DefaultsKey.username) ?? ""
    // The stored password is never loaded into the form: it can only be replaced.
    // An empty field means "keep the stored password".
    @State var password            = ""
    private let hasStoredPassword  = KeychainHelper.hasPassword(forKey: KeychainKey.password)
    @State private var showPassword = false
    @State private var status: Status = .idle
    @State private var certStatus: CaptivePortalService.CertificateStatus?
    @State private var checkingCert = false
    @State var tab: Tab = .account
    @State private var portal = PortalDraft(PortalProfile.load())
    @State private var portalNotice: String?
    // The Portal tab is for administrators: hidden until the shield is clicked 7 times.
    @State private var showPortal = UserDefaults.standard.bool(forKey: DefaultsKey.showPortalSettings)
    @State private var shieldClicks = 0
    @State private var lastShieldClick = Date.distantPast

    private enum Status { case idle, saved, error(String) }
    enum Tab: Hashable { case account, general, portal }

    private var canSave: Bool {
        !loginURL.isEmpty && !username.isEmpty && (!password.isEmpty || hasStoredPassword)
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

            Picker(selection: $tab) {
                Text("Account").tag(Tab.account)
                Text("General").tag(Tab.general)
                if showPortal { Text("Portal").tag(Tab.portal) }
            } label: { EmptyView() }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .frame(maxWidth: .infinity)

            switch tab {
            case .portal:
                PortalSettingsTab(portal: $portal, notice: $portalNotice)
            case .general:
                GeneralSettingsTab(onThemeChange: onThemeChange)
            case .account:
                AccountSettingsTab(loginURL: $loginURL, username: $username, password: $password,
                                   showPassword: $showPassword, certStatus: $certStatus,
                                   checkingCert: $checkingCert, hasStoredPassword: hasStoredPassword)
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

    private func initialCertStatus() -> CaptivePortalService.CertificateStatus? {
        if let cert = service.untrustedCertificate { return .untrusted(cert) }
        if let host = URL(string: loginURL)?.host?.lowercased(),
           CertificateTrustStore.acceptedFingerprint(forHost: host) != nil {
            return .accepted(nil)
        }
        return nil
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
        // The password first: when that fails, nothing is saved and the form stays open
        if !password.isEmpty {
            do {
                try KeychainHelper.save(password: password, forKey: KeychainKey.password)
            } catch {
                status = .error(error.localizedDescription)
                return
            }
        }
        UserDefaults.standard.set(loginURL, forKey: DefaultsKey.loginURL)
        UserDefaults.standard.set(username, forKey: DefaultsKey.username)
        profile.save()   // used from the next login on
        service.clearLoginError()   // new credentials: the old rejection no longer applies
        status = .saved
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self.onClose?() }
    }
}

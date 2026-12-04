import SwiftUI

struct PreferencesView: View {
    @EnvironmentObject var service: ZyWallService
    var onClose: (() -> Void)? = nil

    @State private var loginURL    = UserDefaults.standard.string(forKey: "zyWallURL") ?? ""
    @State private var username    = UserDefaults.standard.string(forKey: "zyWallUsername") ?? ""
    // The stored password is never loaded into the form: it can only be replaced.
    // An empty field means "keep the stored password".
    @State private var password    = ""
    private let hasStoredPassword  = KeychainHelper.hasPassword(forKey: "zyWallPassword")
    @State private var showPassword = false
    @State private var status: Status = .idle
    @State private var certStatus: ZyWallService.CertificateStatus?
    @State private var checkingCert = false

    enum Status { case idle, saved, error(String) }

    var canSave: Bool {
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
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: "ZWUAL")
                        .font(.headline)
                    Text("ZyWall User Agent — Login")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            Divider()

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
                // Connection status badge
                connectionBadge

                Spacer()

                Button("Cancel") { onClose?() }

                Button("Save") { save() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!canSave)
            }
        }
        .padding(20)
        .frame(width: 480)
        .onAppear { certStatus = initialCertStatus() }
        .onChange(of: loginURL) { _, _ in certStatus = initialCertStatus() }
        .onChange(of: service.untrustedCertificate) { _, cert in
            if let cert { certStatus = .untrusted(cert) }
        }
    }

    // MARK: - Certificate

    private var loginHost: String? {
        URL(string: loginURL)?.host?.lowercased()
    }

    private func initialCertStatus() -> ZyWallService.CertificateStatus? {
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
        UserDefaults.standard.set(loginURL, forKey: "zyWallURL")
        UserDefaults.standard.set(username, forKey: "zyWallUsername")
        UserDefaults.standard.removeObject(forKey: "zyWallKeepAliveURL") // legacy setting, no longer used
        if !password.isEmpty {
            KeychainHelper.save(password: password, forKey: "zyWallPassword")
        }
        service.loginError = nil   // new credentials: the old rejection no longer applies
        status = .saved
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self.onClose?() }
    }
}

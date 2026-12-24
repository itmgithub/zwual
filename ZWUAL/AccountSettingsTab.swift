import SwiftUI

/// The Account tab of Settings: login URL, credentials and certificate. The values live
/// in `PreferencesView`, so they survive a switch to the Portal tab.
struct AccountSettingsTab: View {
    @EnvironmentObject private var service: CaptivePortalService
    @Binding var loginURL: String
    @Binding var username: String
    @Binding var password: String
    @Binding var showPassword: Bool
    @Binding var certStatus: CaptivePortalService.CertificateStatus?
    @Binding var checkingCert: Bool
    let hasStoredPassword: Bool

    private var passwordPrompt: LocalizedStringKey {
        hasStoredPassword ? "Saved — type to change" : "password"
    }

    var body: some View {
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
                UntrustedCertificateBox(cert: cert) {
                    service.acceptCertificate(cert)
                    certStatus = .accepted(cert)
                }
            }
        }
    }

    // MARK: - Certificate

    private var loginHost: String? {
        URL(string: loginURL)?.host?.lowercased()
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
}

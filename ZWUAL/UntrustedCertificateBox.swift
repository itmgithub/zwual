import SwiftUI

/// Shows a certificate macOS does not trust, with a button to accept exactly this one.
struct UntrustedCertificateBox: View {
    let cert: CertificateInfo
    let onAccept: () -> Void

    var body: some View {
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
                    Button("Accept certificate") { onAccept() }
                }
            }
            .font(.caption)
            .padding(4)
        }
    }
}

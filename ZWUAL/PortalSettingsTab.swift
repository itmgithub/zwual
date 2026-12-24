import SwiftUI
import AppKit

/// The Portal tab of Settings, for administrators: URLs, bodies and recognition rules.
/// The draft lives in `PreferencesView`, which saves it.
struct PortalSettingsTab: View {
    @Binding var portal: PortalDraft
    @Binding var notice: String?

    var body: some View {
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
                    notice = nil
                }
                .disabled(portal.profile.isDefault)
                Spacer(minLength: 0)
                if let notice {
                    Text(notice)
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

    private func copyProfile() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(portal.profile.json, forType: .string)
        notice = String(localized: "Copied")
    }

    private func pasteProfile() {
        guard let text = NSPasteboard.general.string(forType: .string) else {
            notice = String(localized: "The clipboard contains no text")
            return
        }
        do {
            portal = PortalDraft(try PortalProfile.fromJSON(text))
            notice = String(localized: "Pasted — click Save to use it")
        } catch {
            notice = String(localized: "The clipboard does not contain a valid profile")
        }
    }
}

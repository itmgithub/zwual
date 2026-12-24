import SwiftUI
import AppKit

struct AboutView: View {
    var onClose: (() -> Void)? = nil

    @State private var showLicense = false

    private static let author    = "Mark Feenstra"
    private static let copyright = "(C)2026 (Nobody Owns The Mess Intentionally)"
    private static let email     = "zwual@notmi.nl"

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }
    private var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
    }

    var body: some View {
        VStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)

            VStack(spacing: 3) {
                Text(verbatim: "ZWUAL")
                    .font(.title2.bold())
                Text("Zero Web User Agent — Login")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Text(verbatim: "v\(version) (\(build))")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Divider()

            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 8) {
                GridRow {
                    Text("Author:")
                        .gridColumnAlignment(.trailing)
                        .foregroundColor(.secondary)
                    Text(verbatim: Self.author)
                }
                GridRow {
                    Text("Copyright:")
                        .foregroundColor(.secondary)
                    Text(verbatim: Self.copyright)
                }
                GridRow {
                    Text("E-mail:")
                        .foregroundColor(.secondary)
                    Link(destination: URL(string: "mailto:\(Self.email)")!) {
                        Text(verbatim: Self.email)
                    }
                }
                GridRow {
                    Text("License:")
                        .foregroundColor(.secondary)
                    Button {
                        showLicense.toggle()
                    } label: {
                        Text("BSD 3-Clause License")
                            .underline()
                            .foregroundColor(.accentColor)
                    }
                    .buttonStyle(.plain)
                    .onHover { inside in
                        if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
                    }
                    .popover(isPresented: $showLicense, arrowEdge: .bottom) {
                        LicenseTextView()
                    }
                }
            }
            .font(.callout)

            Text("ZWUAL is not affiliated with or endorsed by Zyxel in any way.")
                .font(.caption2)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)

            Button("Close") { onClose?() }
                .keyboardShortcut(.defaultAction)
        }
        .padding(24)
        .frame(width: 430)
    }
}

private struct LicenseTextView: View {
    private var licenseText: String {
        guard let url = Bundle.main.url(forResource: "LICENSE", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8)
        else { return String(localized: "License text not found.") }
        return text
    }

    var body: some View {
        ScrollView {
            Text(verbatim: licenseText)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
        }
        .frame(width: 560, height: 380)
    }
}

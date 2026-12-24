import Foundation

func heading(_ s: String) { print("\n== \(s)") }
func line(_ label: String, _ value: String) {
    print("  " + label.padding(toLength: 14, withPad: " ", startingAt: 0) + value)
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

func printResponse(_ f: Fetched, redirects: [(Int, URL)]) {
    for (code, url) in redirects { line("redirect", "\(code) → \(url.absoluteString)") }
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

func printCertificates(_ certs: [String: (info: CertificateInfo, trusted: Bool)]) {
    if certs.isEmpty {
        line("TLS", "none (plain HTTP)")
    } else {
        for (host, c) in certs.sorted(by: { $0.key < $1.key }) {
            line("host", host)
            line("trusted", c.trusted
                 ? "yes, macOS trusts it"
                 : "NO (self-signed, expired or wrong name) — accept it in ZWUAL Settings")
            line("subject", c.info.subject)
            line("SHA-256", c.info.fingerprint)
        }
    }
}

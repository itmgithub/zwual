import Foundation

/// Rules that would match this answer, as candidates to copy into Settings.
/// Status and final page are always shown; texts only when the page has a clear message.
func candidateRules(_ f: Fetched) -> [String] {
    var rules = ["status:\(f.status)"]
    if let url = f.url {
        let page = url.lastPathComponent
        if !page.isEmpty, page != "/" { rules.append("url:\(page)") }
        if let code = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name.lowercased() == "error_num" })?.value {
            rules.append("url:error_num=\(code)")
        }
    }
    if let msg = CaptivePortalService.redFontText(in: f.body) { rules.append("text:\(msg)") }
    if let title = firstGroup(#"<title>([^<]*)</title>"#, f.body), title.count <= 60 { rules.append("text:\(title)") }
    let trimmed = f.body.trimmingCharacters(in: .whitespacesAndNewlines)
    if !trimmed.isEmpty, trimmed.count <= 60, !trimmed.contains("<") { rules.append("text:\(trimmed)") }
    return rules
}

// MARK: - Learning rules from a test login

/// Rules that recognise a *failed* answer. Only signals that cannot also appear in a
/// successful answer: an error status, a non-zero `error_num`, the page's error
/// message, or a short plain-text body (keepalive answers such as `-1`).
func failureSignals(_ f: Fetched) -> [String] {
    var rules: [String] = []
    if f.status >= 400 { rules.append("status:\(f.status)") }
    if let url = f.url, let code = URLComponents(url: url, resolvingAgainstBaseURL: false)?
        .queryItems?.first(where: { $0.name.lowercased() == "error_num" })?.value, code != "0" {
        rules.append("url:error_num=\(code)")
    }
    if let msg = CaptivePortalService.redFontText(in: f.body) { rules.append(msg) }
    let trimmed = f.body.trimmingCharacters(in: .whitespacesAndNewlines)
    if !trimmed.isEmpty, trimmed.count <= 60, !trimmed.contains("<") { rules.append(trimmed) }
    return rules
}

/// Rules that recognise a *successful* answer: its final page, title or message, but
/// only those that do not also match one of `others` (answers without a session).
/// Plain-text bodies are left out, because they often hold a changing value
/// (remaining time), and a success rule that stops matching would break logins.
/// The final page only counts when it differs from the `requested` one (a redirect).
func successSignals(_ f: Fetched, requested: URL, notMatching others: [Fetched]) -> [String] {
    var rules: [String] = []
    if let page = f.url?.lastPathComponent, !page.isEmpty, page != "/",
       page.lowercased() != requested.lastPathComponent.lowercased() {
        rules.append("url:\(page)")
    }
    if let title = firstGroup(#"<title>([^<]*)</title>"#, f.body), title.count <= 60 { rules.append(title) }
    if let msg = CaptivePortalService.redFontText(in: f.body) { rules.append(msg) }
    return rules.filter { rule in
        guard let r = ResponseRule(rule) else { return false }
        return !others.contains { r.matches(probed($0)) }
    }
}

/// The profile being probed, with the rules learned from the answers so far.
final class RuleLearner {
    var profile: PortalProfile
    /// True when the profile was changed, so it is printed at the end.
    var learned = false

    init(profile: PortalProfile) { self.profile = profile }

    /// Adds `rules` to the list, unless a rule in the list already recognises `answer`.
    func learn(_ rules: [String], from answer: Fetched,
               into keyPath: WritableKeyPath<PortalProfile, [String]>, name: String) {
        if let known = ResponseRule.firstMatch(in: profile[keyPath: keyPath], for: probed(answer)) {
            line("known", "\(name) already has \"\(known)\"")
            return
        }
        guard !rules.isEmpty else {
            line("not found", "\(name): nothing in this answer that is safe to use as a rule")
            return
        }
        let new = rules.filter { r in !profile[keyPath: keyPath].contains { $0.caseInsensitiveCompare(r) == .orderedSame } }
        guard !new.isEmpty else { return }
        profile[keyPath: keyPath].append(contentsOf: new)
        learned = true
        line("added", "\(name): " + new.map { "\"\($0)\"" }.joined(separator: ", "))
    }
}

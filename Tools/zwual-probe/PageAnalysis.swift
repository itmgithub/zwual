import Foundation

/// An HTTP answer after redirects, as received by the probe.
struct Fetched { let url: URL?; let status: Int; let body: String }

func matched(_ rules: [String], _ f: Fetched) -> String? {
    ResponseRule.firstMatch(in: rules, for: ProbedResponse(finalURL: f.url, statusCode: f.status, body: f.body))?.description
}

func probed(_ f: Fetched) -> ProbedResponse { ProbedResponse(finalURL: f.url, statusCode: f.status, body: f.body) }

// MARK: - Login form

/// The input fields of the page's login form (the form with a password field).
struct LoginForm { var action: String?; var userField: String?; var passwordField: String?; var hidden: [String] }

func loginForm(in html: String) -> LoginForm? {
    guard let re = try? NSRegularExpression(pattern: #"<form\b([^>]*)>(.*?)</form>"#,
                                            options: [.caseInsensitive, .dotMatchesLineSeparators])
    else { return nil }
    for m in re.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
        guard let attrs = Range(m.range(at: 1), in: html).map({ String(html[$0]) }),
              let inner = Range(m.range(at: 2), in: html).map({ String(html[$0]) }) else { continue }
        var form = LoginForm(action: attribute("action", in: attrs), userField: nil, passwordField: nil, hidden: [])
        for tag in allMatches(#"<input\b[^>]*>"#, inner) {
            guard let name = attribute("name", in: tag) else { continue }
            switch (attribute("type", in: tag) ?? "text").lowercased() {
            case "password":               if form.passwordField == nil { form.passwordField = name }
            case "text", "email":          if form.userField == nil { form.userField = name }
            case "hidden":                 form.hidden.append("\(name)=\(attribute("value", in: tag) ?? "")")
            default:                       break
            }
        }
        if form.passwordField != nil { return form }
    }
    return nil
}

func attribute(_ name: String, in tag: String) -> String? {
    firstGroup(#"\b"# + name + #"\s*=\s*["']([^"']*)["']"#, tag)
}

func allMatches(_ pattern: String, _ text: String) -> [String] {
    guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return [] }
    return re.matches(in: text, range: NSRange(text.startIndex..., in: text))
        .compactMap { Range($0.range, in: text).map { String(text[$0]) } }
}

/// The login body with the field names that carry `{username}` / `{password}`
/// renamed to the form's own; other fields stay as they are.
func loginBody(_ body: String, renamingTo form: LoginForm) -> String {
    body.split(separator: "&", omittingEmptySubsequences: false).map { pair -> String in
        let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2 else { return String(pair) }
        if parts[1] == "{username}", let f = form.userField { return "\(f)={username}" }
        if parts[1] == "{password}", let f = form.passwordField { return "\(f)={password}" }
        return String(pair)
    }.joined(separator: "&")
}

// MARK: - Text

func snippet(_ s: String, _ max: Int = 160) -> String {
    let flat = s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        .trimmingCharacters(in: .whitespaces)
    return flat.count > max ? String(flat.prefix(max)) + "…" : flat
}
func firstGroup(_ pattern: String, _ text: String) -> String? {
    guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
          let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
          let r = Range(m.range(at: 1), in: text) else { return nil }
    let v = text[r].trimmingCharacters(in: .whitespacesAndNewlines)
    return v.isEmpty ? nil : v
}

/// Short description of a page: which kind of login page it is and what it says.
func describe(_ html: String, url: URL?) -> String {
    var parts: [String] = []
    if let model = firstGroup(#"model_title"[^>]*>([^<]+)<"#, html) { parts.append("model \"\(model)\"") }
    if CaptivePortalService.containsLoginForm(html) { parts.append("login form") }
    if let msg = CaptivePortalService.redFontText(in: html) { parts.append("message \"\(msg)\"") }
    if let url, let code = URLComponents(url: url, resolvingAgainstBaseURL: false)?
        .queryItems?.first(where: { $0.name.lowercased() == "error_num" })?.value {
        parts.append("error_num=\(code)")
    }
    if html.contains("weblogin.cgi") { parts.append("refers to weblogin.cgi") }
    if parts.isEmpty, let title = firstGroup(#"<title>([^<]*)</title>"#, html) { parts.append("title \"\(title)\"") }
    return parts.isEmpty ? "(\(html.count) bytes, nothing recognised)" : parts.joined(separator: ", ")
}

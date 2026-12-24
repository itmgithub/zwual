import Foundation

// MARK: - Reading the firewall's pages

extension CaptivePortalService {
    static func errorNum(in url: URL?) -> String? {
        guard let url,
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        else { return nil }
        return items.first(where: { $0.name.lowercased() == "error_num" })?.value
    }

    static func errorNum(inHTML html: String) -> String? {
        firstMatch(#"error_num=(-?\d+)"#, in: html, group: 1)
    }

    private static func firstMatch(_ pattern: String, in html: String, group: Int = 0) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
              let range = Range(match.range(at: group), in: html)
        else { return nil }
        return String(html[range])
    }

    /// A `<form name="login">` with a password field.
    static func containsLoginForm(_ html: String) -> Bool {
        firstMatch(#"<form[^>]*\bname\s*=\s*["']login["']"#, in: html) != nil
            && firstMatch(#"type\s*=\s*["']password["']"#, in: html) != nil
    }

    /// Text of the first non-empty element with class `redfont` (where the built-in
    /// login page puts its error message), or nil.
    static func redFontText(in html: String) -> String? {
        guard let raw = firstMatch(#"class\s*=\s*["'][^"']*\bredfont\b[^"']*["'][^>]*>\s*([^<]+?)\s*<"#,
                                   in: html, group: 1)
        else { return nil }
        let text = raw
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
}

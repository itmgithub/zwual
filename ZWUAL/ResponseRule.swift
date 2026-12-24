import Foundation

/// One condition on an HTTP answer. Written as a short string, so rules can be typed
/// one per line in Settings and copied from `zwual-probe`'s output:
///
/// | Rule                 | Matches when |
/// |----------------------|--------------|
/// | `status:401`         | the HTTP status is 401 (`4xx` matches 400–499) |
/// | `url:redirect.cgi`   | the final URL, after redirects, contains the text |
/// | `text:Login denied`  | the page contains the text |
/// | `Login denied`       | same as `text:` |
///
/// Text comparisons ignore case. Empty lines and lines starting with `#` are ignored
/// by the editor before they reach this type.
struct ResponseRule: Equatable, CustomStringConvertible {
    enum Kind: String { case status, url, text }

    let kind: Kind
    let value: String

    init?(_ raw: String) {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, !s.hasPrefix("#") else { return nil }
        var kind = Kind.text
        var value = s
        if let colon = s.firstIndex(of: ":"),
           let k = Kind(rawValue: s[..<colon].trimmingCharacters(in: .whitespaces).lowercased()) {
            kind = k
            value = s[s.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        guard !value.isEmpty else { return nil }
        if kind == .status {
            let v = value.lowercased()
            guard v.count == 3, v.allSatisfy({ $0.isNumber || $0 == "x" }), v.first?.isNumber == true
            else { return nil }
            value = v
        }
        self.kind = kind
        self.value = value
    }

    var description: String { kind == .text ? value : "\(kind.rawValue):\(value)" }

    func matches(_ response: ProbedResponse) -> Bool {
        switch kind {
        case .status:
            let code = String(format: "%03d", response.statusCode)
            return zip(value, code).allSatisfy { pattern, digit in pattern == "x" || pattern == digit }
        case .url:
            return response.finalURL?.absoluteString.range(of: value, options: .caseInsensitive) != nil
        case .text:
            return response.body.range(of: value, options: .caseInsensitive) != nil
        }
    }

    /// The first rule in `rules` that matches, as written by the user.
    static func firstMatch(in rules: [String], for response: ProbedResponse) -> ResponseRule? {
        rules.lazy.compactMap(ResponseRule.init).first { $0.matches(response) }
    }
}

/// What the rules look at: an HTTP answer after redirects.
struct ProbedResponse {
    var finalURL: URL?
    var statusCode: Int
    var body: String
}

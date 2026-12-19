import Foundation

/// Keys for everything ZWUAL stores in `UserDefaults`.
enum DefaultsKey {
    static let loginURL      = "captivePortalURL"
    static let username      = "captivePortalUsername"
    static let portalProfile = "portalProfile"
    /// Certificates the user accepted, `[host: SHA-256 fingerprint]` (see `CertificateTrustStore`).
    static let acceptedCertificates = "acceptedCertificates"
    /// Whether the Portal tab is shown in Settings (revealed by clicking the shield 7 times).
    static let showPortalSettings = "showPortalSettings"
}

/// The firewall-specific part of the protocol: which URLs to call and how to tell from
/// an answer whether a login, keepalive or logout worked.
///
/// The defaults are what ZyWALL/USG firmware uses. Users only need to change them for
/// firmware that behaves differently; `zwual-probe` shows what a firewall answers and
/// reads and prints the same profile as JSON, so it can be copied into Settings.
///
/// **URLs** are resolved against `gw_addr` (see `CaptivePortalService.extractGwAddr`) unless
/// they are absolute. `{mp_idx}` in a URL or a body is replaced by the value found on
/// the login page; `{username}` and `{password}` in the login body by the credentials.
/// All values are form-encoded.
///
/// **Rules** are short strings, one condition each (see `ResponseRule`). For each step
/// the profile's rules are checked first; when none of them decides, the built-in
/// detection is used. The default rules hold every check that can be written as a
/// rule (status codes and texts), so users can see and change them; only structural
/// checks (`error_num`, the login form, redirects) stay built in. The default
/// profile gives the same verdicts as ZWUAL did before portal profiles existed.
struct PortalProfile: Codable, Equatable {
    var loginPath      = "weblogin.cgi"
    /// Form body of the login POST. Change the field names here for firmware that
    /// uses others, or add fields the portal's own form sends.
    var loginBody      = "username={username}&password={password}&mp_idx={mp_idx}"
    var keepAlivePath  = "access.cgi?callback=getTimes"
    var logoutPath     = "setuser.cgi?external"
    var logoutBody     = "perform=logout&mp_idx={mp_idx}"

    /// A login answer matching one of these is a success…
    var loginSuccess: [String]   = []
    /// …and one matching these is a failure. Failure rules win.
    var loginFailure: [String]   = ["invalid password", "invalid username", "login failed", "authentication failed"]
    /// Keepalive answers that mean "still logged in".
    var sessionActive: [String]  = []
    /// Keepalive answers that mean "session gone". These win.
    /// `"-1"` and `=-1` are how external-portal firmware says the session is gone.
    var sessionExpired: [String] = ["status:401", "status:403", "\"-1\"", "=-1"]
    /// Logout answers that mean the firewall ended the session.
    var logoutSuccess: [String]  = []
    /// Logout answers that mean it did not. These win.
    var logoutFailure: [String]  = []

    static let `default` = PortalProfile()

    var isDefault: Bool { self == .default }

    // Decode field by field, so a JSON with only some keys (hand-written or from
    // an older version) still works: missing keys keep their default.
    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = PortalProfile.default
        loginPath      = try container.decodeIfPresent(String.self, forKey: .loginPath)      ?? defaults.loginPath
        loginBody      = try container.decodeIfPresent(String.self, forKey: .loginBody)      ?? defaults.loginBody
        keepAlivePath  = try container.decodeIfPresent(String.self, forKey: .keepAlivePath)  ?? defaults.keepAlivePath
        logoutPath     = try container.decodeIfPresent(String.self, forKey: .logoutPath)     ?? defaults.logoutPath
        logoutBody     = try container.decodeIfPresent(String.self, forKey: .logoutBody)     ?? defaults.logoutBody
        loginSuccess   = try container.decodeIfPresent([String].self, forKey: .loginSuccess)   ?? defaults.loginSuccess
        loginFailure   = try container.decodeIfPresent([String].self, forKey: .loginFailure)   ?? defaults.loginFailure
        sessionActive  = try container.decodeIfPresent([String].self, forKey: .sessionActive)  ?? defaults.sessionActive
        sessionExpired = try container.decodeIfPresent([String].self, forKey: .sessionExpired) ?? defaults.sessionExpired
        logoutSuccess  = try container.decodeIfPresent([String].self, forKey: .logoutSuccess)  ?? defaults.logoutSuccess
        logoutFailure  = try container.decodeIfPresent([String].self, forKey: .logoutFailure)  ?? defaults.logoutFailure
    }

    // MARK: - Storage

    static func load(from defaults: UserDefaults = .standard) -> PortalProfile {
        guard let data = defaults.data(forKey: DefaultsKey.portalProfile),
              let profile = try? JSONDecoder().decode(PortalProfile.self, from: data)
        else { return .default }
        return profile
    }

    func save(to defaults: UserDefaults = .standard) {
        if isDefault {
            defaults.removeObject(forKey: DefaultsKey.portalProfile)
        } else if let data = try? JSONEncoder().encode(self) {
            defaults.set(data, forKey: DefaultsKey.portalProfile)
        }
    }

    // MARK: - JSON (shared with zwual-probe, and copied through the clipboard)

    var json: String {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? enc.encode(self) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    static func fromJSON(_ text: String) throws -> PortalProfile {
        try JSONDecoder().decode(PortalProfile.self, from: Data(text.utf8))
    }

    /// Every rule string that does not parse, for showing in the UI.
    var invalidRules: [String] {
        (loginSuccess + loginFailure + sessionActive + sessionExpired + logoutSuccess + logoutFailure)
            .filter { ResponseRule($0) == nil }
    }

    // MARK: - URLs

    func loginURL(gwAddr: URL, mpIdx: String) -> URL?     { Self.resolve(loginPath, gwAddr: gwAddr, mpIdx: mpIdx) }
    func keepAliveURL(gwAddr: URL, mpIdx: String) -> URL? { Self.resolve(keepAlivePath, gwAddr: gwAddr, mpIdx: mpIdx) }
    func logoutURL(gwAddr: URL, mpIdx: String) -> URL?    { Self.resolve(logoutPath, gwAddr: gwAddr, mpIdx: mpIdx) }

    func loginBody(username: String, password: String, mpIdx: String) -> String {
        Self.fill(loginBody, ["username": username, "password": password, "mp_idx": mpIdx])
    }

    func logoutBody(mpIdx: String) -> String {
        Self.fill(logoutBody, ["mp_idx": mpIdx])
    }

    /// True when the login body sends the password; without it no login can work.
    var loginBodyHasPassword: Bool { loginBody.contains("{password}") }

    /// Replaces `{name}` placeholders with the form-encoded values in one pass, so a
    /// value that itself contains `{password}` is never expanded. Unknown
    /// placeholders are left as they are.
    static func fill(_ template: String, _ values: [String: String]) -> String {
        var out = ""
        var rest = Substring(template)
        while let open = rest.firstIndex(of: "{") {
            out += rest[..<open]
            rest = rest[open...]
            guard let close = rest.firstIndex(of: "}") else { break }
            let name = String(rest[rest.index(after: open)..<close])
            if let value = values[name] {
                out += value.formEncoded
            } else {
                out += rest[open...close]
            }
            rest = rest[rest.index(after: close)...]
        }
        return out + rest
    }

    /// An absolute URL is used as is; anything else is a path (with optional query)
    /// relative to `gwAddr`. `gwAddr` is treated as a directory and a leading `/` is
    /// ignored, so with `gw_addr` = `https://fw` both `weblogin.cgi` and `/weblogin.cgi`
    /// become `https://fw/weblogin.cgi`.
    static func resolve(_ template: String, gwAddr: URL, mpIdx: String) -> URL? {
        let text = template
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "{mp_idx}", with: mpIdx.formEncoded)
        guard !text.isEmpty else { return nil }
        if let abs = URL(string: text), abs.scheme != nil, abs.host != nil { return abs }
        var base = gwAddr.absoluteString
        if !base.hasSuffix("/") { base += "/" }
        guard let baseURL = URL(string: base) else { return nil }
        let relative = text.hasPrefix("/") ? String(text.dropFirst()) : text
        return URL(string: relative, relativeTo: baseURL)?.absoluteURL
    }
}

// MARK: - Rules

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

private extension String {
    /// Percent-encodes for application/x-www-form-urlencoded bodies: everything except
    /// the ASCII unreserved characters `A–Z a–z 0–9 - . _ ~`, non-ASCII as UTF-8.
    /// `.urlQueryAllowed` leaves `&`, `+`, `=` etc. unescaped, and `.alphanumerics`
    /// lets non-ASCII letters (é, ü) through; both would break such passwords.
    var formEncoded: String {
        addingPercentEncoding(withAllowedCharacters: Self.formUnreserved) ?? self
    }

    private static let formUnreserved = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
}

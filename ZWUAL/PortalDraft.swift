import Foundation

/// The portal profile as the form edits it: rules as one text per list, so typing a
/// new line is not undone by converting back and forth on every keystroke.
struct PortalDraft {
    var loginPath: String
    var loginBody: String
    var keepAlivePath: String
    var logoutPath: String
    var logoutBody: String
    var loginSuccess: String
    var loginFailure: String
    var sessionActive: String
    var sessionExpired: String
    var logoutSuccess: String
    var logoutFailure: String

    init(_ profile: PortalProfile) {
        loginPath      = profile.loginPath
        loginBody      = profile.loginBody
        keepAlivePath  = profile.keepAlivePath
        logoutPath     = profile.logoutPath
        logoutBody     = profile.logoutBody
        loginSuccess   = profile.loginSuccess.joined(separator: "\n")
        loginFailure   = profile.loginFailure.joined(separator: "\n")
        sessionActive  = profile.sessionActive.joined(separator: "\n")
        sessionExpired = profile.sessionExpired.joined(separator: "\n")
        logoutSuccess  = profile.logoutSuccess.joined(separator: "\n")
        logoutFailure  = profile.logoutFailure.joined(separator: "\n")
    }

    var profile: PortalProfile {
        var result = PortalProfile()
        result.loginPath      = loginPath.trimmingCharacters(in: .whitespaces)
        result.loginBody      = loginBody.trimmingCharacters(in: .whitespaces)
        result.keepAlivePath  = keepAlivePath.trimmingCharacters(in: .whitespaces)
        result.logoutPath     = logoutPath.trimmingCharacters(in: .whitespaces)
        result.logoutBody     = logoutBody.trimmingCharacters(in: .whitespaces)
        result.loginSuccess   = Self.lines(loginSuccess)
        result.loginFailure   = Self.lines(loginFailure)
        result.sessionActive  = Self.lines(sessionActive)
        result.sessionExpired = Self.lines(sessionExpired)
        result.logoutSuccess  = Self.lines(logoutSuccess)
        result.logoutFailure  = Self.lines(logoutFailure)
        return result
    }

    /// Non-empty lines that are not comments (`#`).
    private static func lines(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
    }
}

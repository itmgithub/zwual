import Foundation

// MARK: - User-visible messages

extension CaptivePortalService {
    static var downgradeMessage: String {
        String(localized: "The login page uses HTTPS, but asks to send your password unencrypted (HTTP). ZWUAL did not send it. Contact your administrator.")
    }

    static func message(forDeniedText text: String?) -> String {
        guard let text else { return String(localized: "Login failed — check username and password") }
        if text.lowercased().contains("denied") {
            return String(localized: "Login denied — check username and password.")
        }
        return String(localized: "The firewall refused the login: \(text)")
    }

    /// Error codes as defined by the portal's own error page.
    static func message(forErrorNum code: String) -> String {
        switch code {
        case "-1":  return String(localized: "Incorrect username or password.")
        case "-2":  return String(localized: "This address is temporarily locked out after too many failed logins.")
        case "-3":  return String(localized: "The maximum number of simultaneous logins has been reached.")
        case "-4":  return String(localized: "You are not allowed to log in. Contact your administrator.")
        case "-5":  return String(localized: "The account has expired.")
        case "-6":  return String(localized: "The allowed time period has run out.")
        case "-7":  return String(localized: "The total data quota has been used up.")
        case "-8":  return String(localized: "The upload quota has been used up.")
        case "-9":  return String(localized: "The download quota has been used up.")
        case "-10": return String(localized: "The maximum number of logins has been reached. Contact your administrator.")
        default:    return String(localized: "Login failed (firewall error \(code)).")
        }
    }

    // MARK: - Error formatting

    func friendlyError(_ error: Error, url: String) -> String {
        let ns = error as NSError
        switch ns.code {
        case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost:
            return String(localized: "Cannot reach \(url). Check that the URL is correct, the Captive Portal is reachable, and that HTTP/HTTPS and the port number are right.")
        case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed:
            return String(localized: "Host name not found: \(url)\nTip: use the IP address instead of a host name.")
        case NSURLErrorTimedOut:
            return String(localized: "Connection timed out. Is the Captive Portal reachable at this address?")
        case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateUntrusted:
            return String(localized: "TLS error: \(ns.localizedDescription)\nTip: check that HTTPS is correct, or use HTTP.")
        case NSURLErrorCannotConnectToHost:
            return String(localized: "Connection refused by \(url). Check the port number.")
        default:
            return String(localized: "\(ns.localizedDescription) (error code \(ns.code))")
        }
    }
}

/// Keys for everything ZWUAL stores in `UserDefaults`.
enum DefaultsKey {
    static let loginURL      = "captivePortalURL"
    static let username      = "captivePortalUsername"
    static let portalProfile = "portalProfile"
    /// Certificates the user accepted, `[host: SHA-256 fingerprint]` (see `CertificateTrustStore`).
    static let acceptedCertificates = "acceptedCertificates"
    /// Whether the Portal tab is shown in Settings (revealed by clicking the shield 7 times).
    static let showPortalSettings = "showPortalSettings"
    /// Light or dark appearance (see `AppTheme`); absent = follow the system.
    static let theme = "theme"
    /// The app's language. macOS defines this key and uses it for its own per-app setting too.
    static let languages = "AppleLanguages"
}

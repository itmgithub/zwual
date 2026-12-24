import Foundation

/// The language of the app. It is stored in the key macOS itself uses for
/// *System Settings → Language & Region → Applications*, so both always agree. macOS
/// reads it when the app starts, so a change needs a restart of ZWUAL.
enum AppLanguage: String, CaseIterable {
    case system = "", english = "en", dutch = "nl"

    /// Language names are shown in their own language, so everyone can find theirs.
    var nativeName: String? {
        switch self {
        case .system:  return nil
        case .english: return "English"
        case .dutch:   return "Nederlands"
        }
    }

    /// Reads only the app's own domain: `UserDefaults.standard` would also return the
    /// language list of the system.
    static func load(domain: String? = Bundle.main.bundleIdentifier,
                     from defaults: UserDefaults = .standard) -> AppLanguage {
        let stored = domain.flatMap { defaults.persistentDomain(forName: $0) }?[DefaultsKey.languages] as? [String]
        guard let first = stored?.first else { return .system }
        // "nl-NL" → "nl"; a language without a translation is shown as English
        return AppLanguage(rawValue: String(first.prefix { $0 != "-" })) ?? .english
    }

    func save(to defaults: UserDefaults = .standard) {
        if self == .system {
            defaults.removeObject(forKey: DefaultsKey.languages)
        } else {
            defaults.set([rawValue], forKey: DefaultsKey.languages)
        }
    }
}

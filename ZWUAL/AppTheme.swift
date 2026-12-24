import AppKit

/// Light or dark appearance of ZWUAL's windows and menu. The menu bar icon is not
/// affected: it always follows the menu bar.
enum AppTheme: String, CaseIterable {
    case system, light, dark

    static func load(from defaults: UserDefaults = .standard) -> AppTheme {
        defaults.string(forKey: DefaultsKey.theme).flatMap(AppTheme.init) ?? .system
    }

    func save(to defaults: UserDefaults = .standard) {
        if self == .system {
            defaults.removeObject(forKey: DefaultsKey.theme)
        } else {
            defaults.set(rawValue, forKey: DefaultsKey.theme)
        }
    }

    /// Nil means: follow the system.
    var appearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light:  return NSAppearance(named: .aqua)
        case .dark:   return NSAppearance(named: .darkAqua)
        }
    }
}

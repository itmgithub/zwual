import Security
import Foundation

/// Account names of the items ZWUAL stores in the Keychain.
enum KeychainKey {
    static let password = "captivePortalPassword"
}

enum KeychainHelper {
    private static let service = Bundle.main.bundleIdentifier ?? "ZWUAL"
    // In-memory cache: after the first Keychain read (one prompt at most) the Keychain
    // is not read again. Used from the main thread and from the login task, so locked.
    private static var cache: [String: String] = [:]
    private static let lock = NSLock()

    static func save(password: String, forKey key: String) {
        lock.withLock { cache[key] = password }
        let data = Data(password.utf8)
        let query: [CFString: Any] = [
            kSecClass:       kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: key,
            kSecValueData:   data,
        ]
        SecItemDelete(query as CFDictionary)
        SecItemAdd(query as CFDictionary, nil)
    }

    static func password(forKey key: String) -> String? {
        if let cached = lock.withLock({ cache[key] }) { return cached }
        let query: [CFString: Any] = [
            kSecClass:       kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: key,
            kSecReturnData:  true,
            kSecMatchLimit:  kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let password = String(data: data, encoding: .utf8)
        else { return nil }
        lock.withLock { cache[key] = password }
        return password
    }

    /// Whether a password is stored, without reading the secret itself.
    static func hasPassword(forKey key: String) -> Bool {
        if lock.withLock({ cache[key] != nil }) { return true }
        let query: [CFString: Any] = [
            kSecClass:       kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: key,
            kSecMatchLimit:  kSecMatchLimitOne,
        ]
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    static func delete(forKey key: String) {
        _ = lock.withLock { cache.removeValue(forKey: key) }
        let query: [CFString: Any] = [
            kSecClass:       kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: key,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

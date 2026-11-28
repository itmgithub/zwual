import Security
import Foundation

enum KeychainHelper {
    private static let service = Bundle.main.bundleIdentifier ?? "ZWUAL"
    // Geheugen-cache: na de eerste Keychain-lezing (één prompt) geen nieuwe lezingen meer
    private static var cache: [String: String] = [:]

    static func save(password: String, forKey key: String) {
        cache[key] = password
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

    static func getPassword(forKey key: String) -> String? {
        if let cached = cache[key] { return cached }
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
        cache[key] = password
        return password
    }

    /// Whether a password is stored, without reading the secret itself.
    static func hasPassword(forKey key: String) -> Bool {
        if cache[key] != nil { return true }
        let query: [CFString: Any] = [
            kSecClass:       kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: key,
            kSecMatchLimit:  kSecMatchLimitOne,
        ]
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    static func delete(forKey key: String) {
        cache.removeValue(forKey: key)
        let query: [CFString: Any] = [
            kSecClass:       kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: key,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

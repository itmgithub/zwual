import Security
import Foundation

/// Account names of the items ZWUAL stores in the Keychain.
enum KeychainKey {
    static let password = "captivePortalPassword"
}

/// The four Security framework calls, replaceable so tests never touch the real Keychain.
struct KeychainBackend {
    var add: (CFDictionary) -> OSStatus = { SecItemAdd($0, nil) }
    var update: (CFDictionary, CFDictionary) -> OSStatus = SecItemUpdate
    var copy: (CFDictionary, UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus = SecItemCopyMatching
    var delete: (CFDictionary) -> OSStatus = SecItemDelete
}

struct KeychainError: LocalizedError {
    let status: OSStatus

    var errorDescription: String? {
        let reason = SecCopyErrorMessageString(status, nil) as String? ?? String(status)
        return String(localized: "The password could not be saved in the Keychain: \(reason)")
    }
}

enum KeychainHelper {
    static var backend = KeychainBackend()

    private static let service = Bundle.main.bundleIdentifier ?? "ZWUAL"
    // In-memory cache: after the first Keychain read (one prompt at most) the Keychain
    // is not read again. Used from the main thread and from the login task, so locked.
    private static var cache: [String: String] = [:]
    private static let lock = NSLock()

    private static func query(_ key: String, _ extra: [CFString: Any] = [:]) -> CFDictionary {
        let base: [CFString: Any] = [
            kSecClass:       kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: key,
        ]
        return base.merging(extra) { $1 } as CFDictionary
    }

    /// Stores the password. An existing item is updated in place, so when that fails
    /// the old password is still there.
    static func save(password: String, forKey key: String) throws {
        let value: [CFString: Any] = [kSecValueData: Data(password.utf8)]
        var status = backend.update(query(key), value as CFDictionary)
        if status == errSecItemNotFound { status = backend.add(query(key, value)) }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
        lock.withLock { cache[key] = password }
    }

    static func password(forKey key: String) -> String? {
        if let cached = lock.withLock({ cache[key] }) { return cached }
        var result: CFTypeRef?
        let search = query(key, [kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne])
        guard backend.copy(search, &result) == errSecSuccess,
              let data = result as? Data,
              let password = String(data: data, encoding: .utf8)
        else { return nil }
        lock.withLock { cache[key] = password }
        return password
    }

    /// Whether a password is stored, without reading the secret itself.
    static func hasPassword(forKey key: String) -> Bool {
        if lock.withLock({ cache[key] != nil }) { return true }
        return backend.copy(query(key, [kSecMatchLimit: kSecMatchLimitOne]), nil) == errSecSuccess
    }

    static func delete(forKey key: String) {
        _ = lock.withLock { cache.removeValue(forKey: key) }
        _ = backend.delete(query(key))
    }
}

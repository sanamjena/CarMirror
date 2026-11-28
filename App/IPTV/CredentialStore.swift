import Foundation
import Security

/// Keeps the Xtream account (including password) in the Keychain, never in UserDefaults.
enum CredentialStore {
    private static let service = "carmirror.xtream"
    private static let accountKey = "default"

    private static var baseQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: accountKey]
    }

    static func load() -> XtreamAccount? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(XtreamAccount.self, from: data)
    }

    @discardableResult
    static func save(_ account: XtreamAccount) -> OSStatus {
        guard let data = try? JSONEncoder().encode(account) else { return errSecParam }
        SecItemDelete(baseQuery as CFDictionary)
        var query = baseQuery
        query[kSecValueData as String] = data
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(query as CFDictionary, nil)
    }

    static func delete() { SecItemDelete(baseQuery as CFDictionary) }
}

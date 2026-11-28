//
//  KeychainStore.swift
//  CarMirror
//
//  Developer: Sanam Jena
//  Date: 28 November 2026
//
//  Purpose:
//  Saves one Codable value per "service" name in the iOS Keychain. Used for the Trakt
//  session (tokens and username), which, like the IPTV password, must not sit in
//  UserDefaults or plain files.
//

import Foundation
import Security

/// Tiny Keychain wrapper: one JSON-encoded value per service name.
enum KeychainStore {
    /// The Keychain query that identifies the item for `service`.
    private static func query(_ service: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: "default"]
    }

    /// Reads and decodes the value for `service`, or nil if none is stored.
    static func load<Value: Decodable>(_ type: Value.Type, service: String) -> Value? {
        var q = query(service)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    /// Replaces the value for `service`. Stored only on this device, readable after the
    /// first unlock (so it works while CarPlay runs with the phone locked).
    @discardableResult
    static func save<Value: Encodable>(_ value: Value, service: String) -> OSStatus {
        guard let data = try? JSONEncoder().encode(value) else { return errSecParam }
        SecItemDelete(query(service) as CFDictionary)
        var q = query(service)
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(q as CFDictionary, nil)
    }

    /// Deletes the value for `service`, if any.
    static func delete(service: String) {
        SecItemDelete(query(service) as CFDictionary)
    }
}

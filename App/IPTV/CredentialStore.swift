//
//  CredentialStore.swift
//  CarMirror
//
//  Developer: Sanam Jena
//  Date: 28 November 2026
//
//  Purpose:
//  Saves, loads and deletes the user's Xtream Codes IPTV login (server URL, username
//  and password) in the iOS Keychain, the encrypted system store meant for secrets.
//  `IPTVModel` uses it to remember the login between launches and to forget it on sign-out.
//

// Foundation supplies `Data`, `JSONEncoder` and `JSONDecoder`.
import Foundation
// Security is the framework that exposes the Keychain (`SecItem...` functions).
import Security

/// Keeps the Xtream account (including password) in the Keychain, never in UserDefaults.
///
/// UserDefaults is a plain, unencrypted file that ends up in backups, so it is the
/// wrong place for a password. The whole `XtreamAccount` is JSON-encoded and stored as
/// one generic-password Keychain item. A case-less `enum` is used as a namespace.
enum CredentialStore {
    /// Keychain "service" name: groups this app's item so it can't clash with others.
    private static let service = "carmirror.xtream"
    /// Keychain "account" name. The app supports one IPTV login, so a fixed key is enough.
    private static let accountKey = "default"

    /// The attributes that identify our single Keychain item. Every operation starts
    /// from this so load, save and delete always address the same item.
    private static var baseQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: accountKey]
    }

    /// Reads the saved login from the Keychain.
    /// - Returns: the account, or `nil` if none is saved, the Keychain is locked, or
    ///   the stored data can't be decoded (for example after a format change).
    static func load() -> XtreamAccount? {
        var query = baseQuery
        // Ask for the item's stored bytes back, and only one match.
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        // The Keychain C API writes its result into this out-parameter.
        var result: AnyObject?
        // Anything other than success (most often "item not found") means "no account".
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        // Turn the JSON bytes back into an account; a decoding failure yields nil.
        return try? JSONDecoder().decode(XtreamAccount.self, from: data)
    }

    /// Saves (or replaces) the login in the Keychain.
    /// - Parameter account: the login to store.
    /// - Returns: the Keychain status code (`errSecSuccess` on success). Callers may
    ///   ignore it, hence `@discardableResult`.
    @discardableResult
    static func save(_ account: XtreamAccount) -> OSStatus {
        // Encode the account as JSON; if that somehow fails, report a parameter error.
        guard let data = try? JSONEncoder().encode(account) else { return errSecParam }
        // Delete any old item first: `SecItemAdd` fails with "duplicate item" if one
        // already exists, so delete-then-add is a simple way to overwrite.
        SecItemDelete(baseQuery as CFDictionary)
        var query = baseQuery
        query[kSecValueData as String] = data
        // "AfterFirstUnlock": readable while the phone is locked (once it has been
        // unlocked after boot), which matters because CarPlay is often used with the
        // phone locked. "ThisDeviceOnly": the password is never copied to iCloud
        // Keychain or into backups restored on another device.
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(query as CFDictionary, nil)
    }

    /// Removes the saved login from the Keychain (used on sign-out). Does nothing if
    /// there is no saved item.
    static func delete() { SecItemDelete(baseQuery as CFDictionary) }
}

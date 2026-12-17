import Foundation
import Security

/// Small wrapper around the login keychain. Other Macs get the key through
/// the password-locked copy in Google Drive, not through iCloud Keychain.
///
/// Note for unsigned (ad-hoc) builds: without a real signing identity the
/// items go to the file-based login keychain, where the ThisDeviceOnly flag
/// has no effect, and the keychain ties access to this exact build. After a
/// rebuild macOS asks once more for access. Signing every build with the same
/// self-signed certificate (SIGN_IDENTITY in scripts/build-app.sh) stops that.
enum Keychain {
    static let service = "Sealdrive"

    static let googleToken = "google-token"
    static let cloudflareToken = "cloudflare-token"
    /// The Backblaze application key (key ID, key and bucket as JSON).
    static let backblazeToken = "backblaze-token"
    static let dropboxToken = "dropbox-token"
    static func masterKey(_ vaultId: String) -> String { "master-key-\(vaultId)" }

    static func get(_ account: String) -> String? {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    static func set(_ value: String, for account: String) -> Bool {
        let data = Data(value.utf8)
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let attrs: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let st = SecItemUpdate(q as CFDictionary, attrs as CFDictionary)
        if st == errSecSuccess { return true }
        if st != errSecItemNotFound { SecItemDelete(q as CFDictionary) }
        var add = q
        attrs.forEach { add[$0.key] = $0.value }
        add[kSecAttrLabel as String] = "Lockling (\(account))"
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    /// Moves an item to a new account name instead of deleting it, and
    /// returns that name. Used when a stored master key stops matching, so
    /// a key that may still open the files is never lost.
    static func setAside(_ account: String) -> String? {
        guard let value = get(account) else { return nil }
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd-HHmmss"
        let kept = "\(account)-set-aside-\(f.string(from: Date()))"
        guard set(value, for: kept), get(kept) == value else { return nil }
        delete(account)
        return kept
    }

    static func delete(_ account: String) {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(q as CFDictionary)
    }
}

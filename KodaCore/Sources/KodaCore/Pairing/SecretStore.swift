import Foundation
import Security

/// Small secrets kept in the Keychain on this device only (never synced), such as the keys that tie
/// an iPhone to an Apple TV. Unlike a cache folder, the system does not clear it when space runs low.
nonisolated public enum SecretStore {
    private static let service = "koda.secrets"

    public static func read(_ account: String) -> Data? {
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query(account).merging([kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]) { $1 } as CFDictionary, &result)
        return status == errSecSuccess ? result as? Data : nil
    }

    @discardableResult
    public static func write(_ data: Data, account: String) -> Bool {
        SecItemDelete(query(account) as CFDictionary)
        let attributes = query(account).merging([
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]) { $1 }
        return SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess
    }

    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }
}

#if canImport(Security)
import Foundation
import Security

/// The listener's API keys, one Keychain item per provider, synced through iCloud Keychain so a
/// key typed on the iPhone is on the Mac too. Where the Keychain refuses (an ad-hoc signed Mac
/// build has no access group, so it can't sync), a file only this user can read stands in on that
/// device, as it does for the YouTube and Last.fm sign-ins.
public struct AIKeyStore: Sendable {
    public enum Read: Sendable, Equatable {
        case found(String)
        /// No key saved for this provider.
        case missing
        /// Something is saved but can't be read right now (the device is locked): the key is
        /// still there, so it isn't offered for re-entry.
        case unreadable
    }

    /// Apart from the original Koda's names, like the fork's other Keychain items.
    public static let service = "com.vullnetosmani.koda.ai"

    let service: String
    let directory: URL

    /// - Parameter directory: where the stand-in files go when the Keychain refuses.
    public init(service: String = AIKeyStore.service, directory: URL) {
        self.service = service
        self.directory = directory
    }

    public func read(_ provider: AIProvider) -> Read {
        var query = query(provider)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess, let data = result as? Data, let key = String(data: data, encoding: .utf8) {
            return .found(key)
        }
        if let data = try? Data(contentsOf: fallback(provider)), let key = String(data: data, encoding: .utf8), !key.isEmpty {
            // A key kept in a file while the Keychain was closed to this build moves into it the
            // first time it can (saving removes the file), so it starts syncing.
            save(key, for: provider)
            return .found(key)
        }
        return status == errSecItemNotFound || status == errSecMissingEntitlement || status == errSecSuccess ? .missing : .unreadable
    }

    /// False when neither the Keychain nor the stand-in file could keep it.
    @discardableResult
    public func save(_ key: String, for provider: AIProvider) -> Bool {
        let value = Data(key.utf8)
        let query = query(provider, synchronizable: true)
        // Update in place first: deleting and re-adding would leave a moment with no key, and
        // a locked Keychain refuses both halves anyway.
        var status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: value] as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = value
            // Synced items can't be restricted to this device; they need an accessibility that
            // iCloud Keychain can move.
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            status = SecItemAdd(item as CFDictionary, nil)
        }
        if status == errSecSuccess {
            try? FileManager.default.removeItem(at: fallback(provider))
            return true
        }
        // Locked rather than unsupported: the old key is still there; try again later.
        guard status == errSecMissingEntitlement || status == errSecItemNotFound else { return false }
        return writeFallback(value, provider)
    }

    public func delete(_ provider: AIProvider) {
        SecItemDelete(query(provider) as CFDictionary)
        try? FileManager.default.removeItem(at: fallback(provider))
    }

    /// Matches the item whether or not it syncs (a key saved before sync was available, or by
    /// another device), and creates it as syncing.
    private func query(_ provider: AIProvider, synchronizable: Bool = false) -> [String: Any] {
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: provider.rawValue,
                                    kSecAttrSynchronizable as String: synchronizable ? true : kSecAttrSynchronizableAny]
        #if os(macOS)
        // Synced items live in the data protection keychain, which macOS asks for by name.
        query[kSecUseDataProtectionKeychain as String] = true
        #endif
        return query
    }

    private func fallback(_ provider: AIProvider) -> URL {
        directory.appending(path: "ai-\(provider.rawValue).key")
    }

    private func writeFallback(_ data: Data, _ provider: AIProvider) -> Bool {
        let url = fallback(provider)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard (try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])) != nil else { return false }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var excluded = url
        try? excluded.setResourceValues(values)
        return true
    }
}
#endif

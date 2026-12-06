#if canImport(Security)
import Foundation
import Security
import Testing
@testable import KodaCore

/// The fork's one-time copy of the original Koda's sign-ins into its own Keychain services,
/// against the real Keychain under throwaway service names.
@Suite(.serialized) struct KeychainAdoptionTests {
    let directory = FileManager.default.temporaryDirectory.appending(path: "keychain-adoption-\(UUID().uuidString)")
    let legacyService = "koda.tests.legacy.\(UUID().uuidString)"
    let service = "koda.tests.own.\(UUID().uuidString)"

    @Test func copiesSignInsTheForkDoesNotHaveAndLeavesTheOriginals() {
        let legacy = AccountKeychain(service: legacyService, directory: directory)
        let own = AccountKeychain(service: service, directory: directory)
        let signedIn = UUID(), alreadyHere = UUID(), signedOut = UUID()
        defer { for id in [signedIn, alreadyHere, signedOut] { legacy.delete(id); own.delete(id) } }
        legacy.save(YouTubeCookies(header: "SAPISID=original"), for: signedIn)
        legacy.save(YouTubeCookies(header: "SAPISID=stale"), for: alreadyHere)
        own.save(YouTubeCookies(header: "SAPISID=newer"), for: alreadyHere)

        #expect(own.adopt(from: legacyService, profiles: [signedIn, alreadyHere, signedOut]))

        #expect(sapisid(own.read(signedIn)) == "original")
        #expect(sapisid(own.read(alreadyHere)) == "newer")
        #expect(own.read(signedOut) == .missing)
        // The original app still has its own sign-in.
        #expect(sapisid(legacy.read(signedIn)) == "original")
    }

    @MainActor @Test func copiesLastFMCredentialsAndNeverOverwrites() throws {
        defer {
            LastFM(directory: directory, keychainService: legacyService).disconnect()
            LastFM(directory: directory, keychainService: service).disconnect()
            try? FileManager.default.removeItem(at: directory)
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // Nothing saved anywhere: nothing to copy, and that counts as done.
        #expect(LastFM.adoptCredentials(directory: directory, from: legacyService, to: service))
        #expect(!LastFM(directory: directory, keychainService: service).isConnected)

        try saveLastFM(apiKey: "original", under: legacyService)
        #expect(LastFM.adoptCredentials(directory: directory, from: legacyService, to: service))
        let own = LastFM(directory: directory, keychainService: service)
        #expect(own.apiKey == "original" && own.user == "listener" && own.isConnected)
        #expect(LastFM(directory: directory, keychainService: legacyService).apiKey == "original")

        // Once the fork has its own, the original's never replaces it.
        try saveLastFM(apiKey: "changed", under: legacyService)
        #expect(LastFM.adoptCredentials(directory: directory, from: legacyService, to: service))
        #expect(LastFM(directory: directory, keychainService: service).apiKey == "original")
    }

    /// Writes credentials the way `LastFM` keeps them, as signing in would.
    private func saveLastFM(apiKey: String, under service: String) throws {
        let json = #"{"apiKey":"\#(apiKey)","secret":"s","session":"k","user":"listener","token":""}"#
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: "credentials"]
        SecItemDelete(query as CFDictionary)
        var item = query
        item[kSecValueData as String] = Data(json.utf8)
        let status = SecItemAdd(item as CFDictionary, nil)
        try #require(status == errSecSuccess, "Keychain refused the test item: \(status)")
    }

    private func sapisid(_ read: AccountKeychain.Read) -> String? {
        if case .found(let cookies) = read { cookies.sapisid } else { nil }
    }
}
#endif

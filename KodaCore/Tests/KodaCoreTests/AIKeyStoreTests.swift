#if canImport(Security)
import Foundation
@testable import KodaCore
import Testing

/// The API keys against the real Keychain (or the stand-in file where this process has none),
/// under throwaway names.
@Suite("AI keys", .serialized)
struct AIKeyStoreTests {
    let directory = FileManager.default.temporaryDirectory.appending(path: "ai-keys-\(UUID().uuidString)")
    let service = "koda.tests.ai.\(UUID().uuidString)"

    @Test func aKeyIsKeptReplacedAndRemoved() {
        let store = AIKeyStore(service: service, directory: directory)
        defer {
            for provider in AIProvider.allCases { store.delete(provider) }
            try? FileManager.default.removeItem(at: directory)
        }
        #expect(store.read(.openAI) == .missing)
        #expect(store.save("sk-one", for: .openAI))
        #expect(store.read(.openAI) == .found("sk-one"))
        // Saving again replaces it, and each provider has its own.
        #expect(store.save("sk-two", for: .openAI))
        #expect(store.save("g-key", for: .gemini))
        #expect(store.read(.openAI) == .found("sk-two"))
        #expect(store.read(.gemini) == .found("g-key"))
        #expect(store.read(.groq) == .missing)
        store.delete(.openAI)
        #expect(store.read(.openAI) == .missing)
        #expect(store.read(.gemini) == .found("g-key"))
    }

    @Test func aStandInFileIsPrivateToTheUser() throws {
        let store = AIKeyStore(service: service, directory: directory)
        defer {
            store.delete(.groq)
            try? FileManager.default.removeItem(at: directory)
        }
        #expect(store.save("gsk-secret", for: .groq))
        let file = directory.appending(path: "ai-groq.key")
        // Where the Keychain refuses (no access group in this process), the file holds it, 0600.
        if FileManager.default.fileExists(atPath: file.path) {
            let permissions = try #require(FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int)
            #expect(permissions == 0o600)
        }
    }

    @Test func providersAreDescribed() {
        #expect(AIProvider.allCases.filter(\.isCloud).count == 4)
        #expect(AIProvider.apple.baseURL == nil)
        #expect(AIProvider.allCases.filter(\.isCloud).allSatisfy { $0.baseURL?.scheme == "https" })
        #expect(AIProvider.groq.sectionWords < AIProvider.openAI.sectionWords)
        #expect(AIProvider.openAI.isTextModel("gpt-4o") && !AIProvider.openAI.isTextModel("text-embedding-3-small"))
    }
}
#endif

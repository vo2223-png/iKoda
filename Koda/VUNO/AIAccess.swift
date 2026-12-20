import KodaCore
import SwiftUI

/// The listener's API keys for the cloud AI providers and the models each key can use. Keys live
/// in the Keychain (`AIKeyStore`, synced through iCloud Keychain); only whether one exists is held
/// here, and a key is read only to make a request.
@MainActor
@Observable
final class AIAccess {
    private let keys: AIKeyStore
    private let cloud = AICloud()
    private(set) var saved: Set<AIProvider> = []
    private(set) var models: [AIProvider: [String]] = [:]
    private(set) var loading: Set<AIProvider> = []
    /// What went wrong asking a provider for its models, to show beside them.
    private(set) var modelFailure: [AIProvider: String] = [:]

    init(directory: URL) {
        keys = AIKeyStore(directory: directory)
        for provider in AIProvider.allCases where provider.isCloud {
            // A key that can't be read just now (locked device) is still there.
            if keys.read(provider) != .missing { saved.insert(provider) }
        }
    }

    func hasKey(_ provider: AIProvider) -> Bool { saved.contains(provider) }

    /// The keys held, for pairing an Apple TV. Read only when the person confirms the code on both screens.
    func exportKeys() -> [AIProvider: String] {
        var found: [AIProvider: String] = [:]
        for provider in AIProvider.allCases where provider.isCloud {
            if case .found(let key) = keys.read(provider) { found[provider] = key }
        }
        return found
    }

    /// Keeps `key` for `provider`, false when it can't be stored.
    func save(_ key: String, for provider: AIProvider) -> Bool {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, keys.save(key, for: provider) else { return false }
        saved.insert(provider)
        models[provider] = nil
        modelFailure[provider] = nil
        return true
    }

    func remove(_ provider: AIProvider) {
        keys.delete(provider)
        saved.remove(provider)
        models[provider] = nil
        modelFailure[provider] = nil
    }

    /// The provider's models, once per run unless `refresh`.
    func loadModels(_ provider: AIProvider, refresh: Bool = false) async {
        guard provider.isCloud, hasKey(provider), !loading.contains(provider), refresh || models[provider] == nil,
              case .found(let key) = keys.read(provider) else { return }
        loading.insert(provider)
        defer { loading.remove(provider) }
        do {
            models[provider] = try await cloud.models(provider, key: key)
            modelFailure[provider] = nil
        } catch is CancellationError {
        } catch {
            modelFailure[provider] = error.localizedDescription
        }
    }

    /// What reads a video for `provider` with `model`.
    func reader(for provider: AIProvider, model: String) throws -> any ReadingModel {
        guard provider.isCloud else { return OnDeviceReader() }
        guard case .found(let key) = keys.read(provider) else { throw AIError.missingKey(provider) }
        guard !model.isEmpty else { throw AIError.noModel(provider) }
        return CloudReader(provider: provider, model: model, key: key, cloud: cloud)
    }
}

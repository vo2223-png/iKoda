import Foundation

/// What an iPhone hands an Apple TV when they are paired: the library, the summaries it has written
/// and the AI keys. Never the YouTube sign-in. It is added to what the TV already holds and takes
/// nothing away from it.
nonisolated public struct PairingBundle: Codable, Sendable {
    public var format = 1
    /// The library as a sync file (`SyncFile`), so it merges the way another device's would.
    public var library: Data
    public var digests: [String: VideoDigest]
    /// API keys by provider.
    public var keys: [AIProvider: String]
    /// The model chosen for each provider.
    public var models: [AIProvider: String]

    public init(library: Data, digests: [String: VideoDigest], keys: [AIProvider: String], models: [AIProvider: String]) {
        self.library = library
        self.digests = digests
        self.keys = keys
        self.models = models
    }

    /// A summary the other side lacks is taken; where both have one, the newer stands.
    public static func merging(_ mine: [String: VideoDigest], with theirs: [String: VideoDigest]) -> [String: VideoDigest] {
        mine.merging(theirs) { $0.made >= $1.made ? $0 : $1 }
    }
}

public extension Library {
    /// This library as another device can take it in. Written like a sync file with nothing marked
    /// removed, so the other side only ever adds.
    func pairingData(device: String, now: Date = Date()) -> Data? {
        flush()
        let state = syncState
        let file = SyncFile(device: device, written: now, present: [:], gone: [:], snapshot: state.snapshot, history: state.history)
        return try? JSONEncoder().encode(file)
    }

    /// Adds what a paired device's library holds. Nothing here is removed.
    @discardableResult
    func merge(pairedData data: Data, now: Date = Date()) -> Bool {
        guard let file = try? JSONDecoder().decode(SyncFile.self, from: data), file.format == 1 else { return false }
        var merge = SyncMerge(local: syncState, ledger: SyncLedger(), remotes: [file], now: now)
        merge.run()
        adopt(merge.state)
        flush()
        return true
    }
}

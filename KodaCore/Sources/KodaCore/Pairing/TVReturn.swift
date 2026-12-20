import CryptoKit
import Foundation

/// What an Apple TV hands back to the iPhone that paired with it: only what was done on the TV since the
/// phone last heard, so a video finished in the living room is watched on the phone too. It rides on the
/// reply to an update, sealed with the same key under its own derived key, and it only ever adds.
public extension TVLink {
    /// One profile's news from the TV.
    nonisolated struct ReturnedProfile: Codable, Sendable {
        public var id: UUID
        /// What the TV did (`Library.returnData`), as a sync file the phone merges; nil when it only wrote summaries.
        public var library: Data?
        /// Summaries written on the TV since the phone last heard.
        public var digests: [String: VideoDigest]

        public init(id: UUID, library: Data?, digests: [String: VideoDigest]) {
            self.id = id
            self.library = library
            self.digests = digests
        }
    }

    private struct Return: Codable {
        var sent: Date
        var profiles: [ReturnedProfile]
    }

    private static let returnInfo = "koda-return-1"

    static func sealReturn(_ profiles: [ReturnedProfile], key: Data, now: Date = Date()) throws -> Data {
        let plain = try JSONEncoder().encode(Return(sent: now, profiles: profiles))
        guard let sealed = try AES.GCM.seal(plain, using: cipher(key, info: returnInfo)).combined else { throw Failure.cannotOpen }
        return sealed
    }

    /// What the TV sent back, and when it sealed it by its own clock: the phone keeps that time to say
    /// what it already has.
    static func openReturn(_ sealed: Data, key: Data, now: Date = Date()) throws -> (profiles: [ReturnedProfile], sent: Date) {
        guard let box = try? AES.GCM.SealedBox(combined: sealed),
              let plain = try? AES.GCM.open(box, using: cipher(key, info: returnInfo)),
              let value = try? JSONDecoder().decode(Return.self, from: plain) else { throw Failure.cannotOpen }
        guard abs(now.timeIntervalSince(value.sent)) <= updateLifetime else { throw Failure.stale }
        return (value.profiles, value.sent)
    }
}

public extension Library {
    /// What this device did with videos after `since`, as a sync file another device merges: where it left
    /// the videos it played, those videos in the watched list, and the moments it saved. Nothing else goes,
    /// so what the other device removed meanwhile can't come back. Nil when there is nothing.
    func returnData(device: String, since: Date, now: Date = Date()) -> Data? {
        flush()
        var snapshot = Snapshot()
        snapshot.videoProgress = videoProgress.filter { $0.value.device == device && ($0.value.updated ?? .distantPast) > since }
        snapshot.watched = watched.filter { snapshot.videoProgress[$0.id] != nil }
        snapshot.savedMoments = savedMoments.filter { $0.saved > since }
        guard !snapshot.videoProgress.isEmpty || !snapshot.savedMoments.isEmpty else { return nil }
        let file = SyncFile(device: device, written: now, present: [:], gone: [:], snapshot: snapshot, history: [])
        return try? JSONEncoder().encode(file)
    }
}

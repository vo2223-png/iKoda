import Foundation

/// One profile as an iPhone hands it to an Apple TV: who it is, what it holds, and, only when the
/// listener chose to send it, the YouTube sign-in.
nonisolated public struct PairedProfile: Codable, Sendable {
    public var profile: KodaProfile
    /// The profile's library as a sync file (`SyncFile`), so it merges the way another device's would.
    public var library: Data
    public var digests: [String: VideoDigest]
    /// The account's cookies. Present only when the listener turned on "Send YouTube sign-in" for
    /// this profile.
    public var cookies: YouTubeCookies?
    /// The watch history imported from YouTube, which no sync carries. Sent when pairing, not with updates.
    public var archive: HistoryArchive?

    public init(profile: KodaProfile, library: Data, digests: [String: VideoDigest], cookies: YouTubeCookies? = nil, archive: HistoryArchive? = nil) {
        self.profile = profile
        self.library = library
        self.digests = digests
        self.cookies = cookies
        self.archive = archive
    }
}

/// What an iPhone hands an Apple TV when they are paired: the profiles it chose, their libraries and
/// summaries, and the AI keys. A profile's YouTube sign-in goes only where the listener turned it on.
/// It is added to what the TV already holds and takes nothing away from it.
nonisolated public struct PairingBundle: Codable, Sendable {
    public var format = 2
    public var profiles: [PairedProfile]
    /// API keys by provider.
    public var keys: [AIProvider: String]
    /// The model chosen for each provider.
    public var models: [AIProvider: String]
    /// The secret this pairing makes, which lets the iPhone start videos on the TV later (`TVLink`).
    public var link: Data?

    public init(profiles: [PairedProfile], keys: [AIProvider: String], models: [AIProvider: String], link: Data? = nil) {
        self.profiles = profiles
        self.keys = keys
        self.models = models
        self.link = link
    }

    /// A summary the other side lacks is taken; where both have one, the newer stands.
    public static func merging(_ mine: [String: VideoDigest], with theirs: [String: VideoDigest]) -> [String: VideoDigest] {
        mine.merging(theirs) { $0.made >= $1.made ? $0 : $1 }
    }

    /// The profile as the receiving device keeps it. Where this device already holds the profile its
    /// own state stands, bar what the phone says about the person; the sign-in is the account's only
    /// when cookies came with it, so a profile sent without them is never left looking signed in.
    @MainActor
    public static func incoming(_ paired: PairedProfile, existing: KodaProfile?) -> KodaProfile {
        var profile = paired.profile
        if paired.cookies != nil {
            profile.kind = .youtube
            profile.isExpired = false
        } else if let existing, existing.isSignedIn {
            profile.kind = .youtube
            profile.handle = existing.handle
            profile.accountPhoto = existing.accountPhoto
            profile.datasyncId = existing.datasyncId
            profile.isExpired = existing.isExpired
        } else {
            profile.kind = .device
            profile.handle = nil
            profile.accountPhoto = nil
            profile.datasyncId = nil
            profile.isExpired = false
        }
        // A photo stays on the phone; a drawn picture stands in.
        if profile.picture == .photo { profile.picture = .drawn }
        if profile.picture == .account, profile.accountPhoto == nil { profile.picture = .drawn }
        return profile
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

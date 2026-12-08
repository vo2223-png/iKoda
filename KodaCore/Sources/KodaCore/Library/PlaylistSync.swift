import Foundation

/// What a signed-in account holds of one playlist made here.
public struct PlaylistLink: Codable, Sendable, Equatable {
    /// The playlist's id on the account (`PL…`).
    public var accountId: String
    public var name: String
    public var summary: String
    public var songIds: [String]

    public init(accountId: String, name: String, summary: String, songIds: [String]) {
        self.accountId = accountId
        self.name = name
        self.summary = summary
        self.songIds = songIds
    }
}

/// One thing to send so the account's copy of a playlist matches the one made here.
public enum PlaylistSyncStep: Sendable, Equatable {
    /// New on the account, starting with up to `PlaylistSync.createLimit` of its songs.
    case create(UUID, name: String, summary: String, songIds: [String])
    case rename(UUID, accountId: String, name: String)
    case describe(UUID, accountId: String, summary: String)
    case add(UUID, accountId: String, songIds: [String])
    case remove(UUID, accountId: String, songId: String)
    /// The playlist was deleted here; the first id is the one its link was kept under.
    case delete(UUID, accountId: String)
}

extension PlaylistSyncStep {
    /// The playlist made here that the step is about.
    public var playlistId: UUID {
        switch self {
        case .create(let id, _, _, _), .rename(let id, _, _), .describe(let id, _, _),
             .add(let id, _, _), .remove(let id, _, _), .delete(let id, _): id
        }
    }
}

/// Works out what a playlist's account copy still lacks by comparing it with what the account
/// was last told (`AccountMirror.playlistLinks`), the way Library sync compares likes. Because
/// every step is recorded only once the account took it, a send cut short by the network resumes
/// where it stopped and a change made offline is simply the difference next time.
public enum PlaylistSync {
    public static let createLimit = 100
    public static let addBatch = 50

    public static func steps(for playlists: [UserPlaylist], links: [UUID: PlaylistLink]) -> [PlaylistSyncStep] {
        var steps: [PlaylistSyncStep] = []
        for playlist in playlists {
            let summary = playlist.summary ?? ""
            let ids = playlist.songs.map(\.id)
            guard let link = links[playlist.id] else {
                steps.append(.create(playlist.id, name: playlist.name, summary: summary, songIds: Array(ids.prefix(createLimit))))
                continue
            }
            if link.name != playlist.name { steps.append(.rename(playlist.id, accountId: link.accountId, name: playlist.name)) }
            if link.summary != summary { steps.append(.describe(playlist.id, accountId: link.accountId, summary: summary)) }
            let wanted = Set(ids)
            for id in link.songIds where !wanted.contains(id) {
                steps.append(.remove(playlist.id, accountId: link.accountId, songId: id))
            }
            let held = Set(link.songIds)
            let missing = ids.filter { !held.contains($0) }
            for start in stride(from: 0, to: missing.count, by: addBatch) {
                steps.append(.add(playlist.id, accountId: link.accountId, songIds: Array(missing[start..<min(start + addBatch, missing.count)])))
            }
        }
        let here = Set(playlists.map(\.id))
        for (id, link) in links where !here.contains(id) {
            steps.append(.delete(id, accountId: link.accountId))
        }
        return steps
    }
}

extension AccountMirror {
    /// Remember that the account took `step`. `createdId` is the new playlist's id for a create.
    public mutating func record(_ step: PlaylistSyncStep, createdId: String? = nil) {
        switch step {
        case .create(let id, let name, let summary, let songIds):
            guard let createdId else { return }
            playlistLinks[id] = PlaylistLink(accountId: createdId, name: name, summary: summary, songIds: songIds)
        case .rename(let id, _, let name): playlistLinks[id]?.name = name
        case .describe(let id, _, let summary): playlistLinks[id]?.summary = summary
        case .add(let id, _, let songIds): playlistLinks[id]?.songIds.append(contentsOf: songIds)
        case .remove(let id, _, let songId): playlistLinks[id]?.songIds.removeAll { $0 == songId }
        case .delete(let id, _): playlistLinks[id] = nil
        }
    }
}

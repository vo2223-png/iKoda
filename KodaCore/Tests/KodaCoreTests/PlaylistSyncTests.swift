import Foundation
import Testing
@testable import KodaCore

@Suite struct PlaylistSyncTests {
    private func song(_ id: String) -> Song { Song(id: id, title: id, artistLine: "A") }

    @Test func newPlaylistIsCreatedWithItsFirstHundred() {
        let playlist = UserPlaylist(name: "Run", songs: (0..<130).map { song("s\($0)") })
        let steps = PlaylistSync.steps(for: [playlist], links: [:])
        guard case .create(_, let name, _, let ids) = steps.first else { Issue.record("no create"); return }
        #expect(name == "Run")
        #expect(ids.count == 100)
        #expect(steps.count == 1)
    }

    @Test func recordedCreateLeavesOnlyTheRest() {
        let playlist = UserPlaylist(name: "Run", songs: (0..<130).map { song("s\($0)") })
        var mirror = AccountMirror()
        mirror.record(PlaylistSync.steps(for: [playlist], links: [:])[0], createdId: "PLx")
        let steps = PlaylistSync.steps(for: [playlist], links: mirror.playlistLinks)
        #expect(steps == [.add(playlist.id, accountId: "PLx", songIds: (100..<130).map { "s\($0)" })])
    }

    @Test func differencesBecomeSteps() {
        var playlist = UserPlaylist(name: "Run", songs: [song("a"), song("b")])
        let link = PlaylistLink(accountId: "PLx", name: "Old", summary: "", songIds: ["a", "gone"])
        playlist.summary = "Fast"
        let steps = PlaylistSync.steps(for: [playlist], links: [playlist.id: link])
        #expect(steps == [
            .rename(playlist.id, accountId: "PLx", name: "Run"),
            .describe(playlist.id, accountId: "PLx", summary: "Fast"),
            .remove(playlist.id, accountId: "PLx", songId: "gone"),
            .add(playlist.id, accountId: "PLx", songIds: ["b"]),
        ])
    }

    @Test func deletedPlaylistIsDeletedFromTheAccountOnceThenForgotten() {
        let id = UUID()
        var mirror = AccountMirror()
        mirror.playlistLinks[id] = PlaylistLink(accountId: "PLx", name: "Gone", summary: "", songIds: [])
        let steps = PlaylistSync.steps(for: [], links: mirror.playlistLinks)
        #expect(steps == [.delete(id, accountId: "PLx")])
        mirror.record(steps[0])
        #expect(PlaylistSync.steps(for: [], links: mirror.playlistLinks).isEmpty)
    }

    @Test func insyncPlaylistNeedsNothing() {
        let playlist = UserPlaylist(name: "Run", songs: [song("a")])
        let link = PlaylistLink(accountId: "PLx", name: "Run", summary: "", songIds: ["a"])
        #expect(PlaylistSync.steps(for: [playlist], links: [playlist.id: link]).isEmpty)
    }

    @Test func linksSurviveTheMirrorFile() throws {
        var mirror = AccountMirror()
        let id = UUID()
        mirror.playlistLinks[id] = PlaylistLink(accountId: "PLx", name: "Run", summary: "", songIds: ["a"])
        let back = try JSONDecoder().decode(AccountMirror.self, from: JSONEncoder().encode(mirror))
        #expect(back.playlistLinks == mirror.playlistLinks)
        // A mirror written before links existed still opens.
        #expect(try JSONDecoder().decode(AccountMirror.self, from: Data("{}".utf8)).playlistLinks.isEmpty)
    }
}

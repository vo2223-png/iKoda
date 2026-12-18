import Foundation
import Testing
@testable import KodaCore

/// Two devices played against each other through a shared folder, as iCloud would carry it.
@MainActor
@Suite struct LibrarySyncTests {
    private struct Device {
        let library: Library
        let sync: LibrarySync
    }

    private let folder: URL
    private let phone: Device
    private let pad: Device

    init() throws {
        func temp() throws -> URL {
            let url = FileManager.default.temporaryDirectory.appending(path: "koda-sync-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        }
        folder = try temp()
        func device(_ name: String) throws -> Device {
            let library = Library(directory: try temp())
            return Device(library: library, sync: LibrarySync(library: library, deviceID: name))
        }
        phone = try device("phone")
        pad = try device("pad")
    }

    private func song(_ id: String) -> Song { Song(id: id, title: id, artistLine: "A") }
    private func video(_ id: String) -> Video { Video(id: id, title: id) }
    private func at(_ minutes: Double) -> Date { Date(timeIntervalSince1970: 1_800_000_000 + minutes * 60) }

    private func sync(_ device: Device, at minutes: Double) async {
        await device.sync.sync(in: folder, now: at(minutes))
    }

    @Test func anEmptyDeviceTakesWhatTheOtherHolds() async {
        phone.library.setLiked(song("a"), true)
        phone.library.toggleSave(AlbumSummary(id: "MPRE1", title: "Album", artistLine: "X"))
        phone.library.recordPlay(song("a"), at: at(1))
        phone.library.recordWatch(video("v"))
        phone.library.saveMoment(video("v"), at: 30, quote: "a passage")
        await sync(phone, at: 5)
        await sync(pad, at: 6)

        #expect(pad.library.isLiked(song("a")))
        #expect(pad.library.isSaved(album: "MPRE1"))
        #expect(pad.library.history.map(\.song.id) == ["a"])
        #expect(pad.library.recent.map(\.id) == ["a"])
        #expect(pad.library.plays(of: song("a")) == 1)
        #expect(pad.library.watched.map(\.id) == ["v"])
        #expect(pad.library.savedMoments.map(\.quote) == ["a passage"])
    }

    @Test func aNewDeviceNeverEmptiesTheOneThatWasFull() async {
        phone.library.setLiked(song("a"), true)
        phone.library.recordPlay(song("a"), at: at(1))
        await sync(pad, at: 2)   // the empty one writes its file first
        await sync(phone, at: 3)
        await sync(pad, at: 4)

        #expect(phone.library.isLiked(song("a")))
        #expect(phone.library.history.count == 1)
        #expect(pad.library.isLiked(song("a")))
    }

    @Test func whatEachAddedIsKeptByBoth() async {
        phone.library.setLiked(song("a"), true)
        pad.library.setLiked(song("b"), true)
        await sync(phone, at: 1)
        await sync(pad, at: 2)
        await sync(phone, at: 3)

        #expect(Set(phone.library.liked.map(\.id)) == ["a", "b"])
        #expect(Set(pad.library.liked.map(\.id)) == ["a", "b"])
    }

    @Test func aRemovalReachesTheOtherDevice() async {
        phone.library.setLiked(song("a"), true)
        phone.library.setLiked(song("b"), true)
        await sync(phone, at: 1)
        await sync(pad, at: 2)
        #expect(pad.library.liked.count == 2)

        phone.library.setLiked(song("a"), false)
        await sync(phone, at: 3)
        await sync(pad, at: 4)

        #expect(pad.library.liked.map(\.id) == ["b"])
        #expect(phone.library.liked.map(\.id) == ["b"])
    }

    @Test func aLikeMadeAfterTheRemovalWins() async {
        phone.library.setLiked(song("a"), true)
        await sync(phone, at: 1)
        await sync(pad, at: 2)
        phone.library.setLiked(song("a"), false)
        await sync(phone, at: 3)
        await sync(pad, at: 4)
        #expect(!pad.library.isLiked(song("a")))

        pad.library.setLiked(song("a"), true)   // liked again, later than the phone removed it
        await sync(pad, at: 5)
        await sync(phone, at: 6)

        #expect(phone.library.isLiked(song("a")))
        #expect(pad.library.isLiked(song("a")))
    }

    @Test func playsFromBothDevicesAreAllCountedOnce() async {
        phone.library.recordPlay(song("a"), at: at(1))
        phone.library.recordPlay(song("a"), at: at(2))
        pad.library.recordPlay(song("a"), at: at(3))
        await sync(phone, at: 4)
        await sync(pad, at: 5)
        await sync(phone, at: 6)
        await sync(pad, at: 7)   // a second round must not count anything again

        #expect(phone.library.history.count == 3)
        #expect(pad.library.history.count == 3)
        #expect(phone.library.plays(of: song("a")) == 3)
        #expect(pad.library.plays(of: song("a")) == 3)
        #expect(pad.library.history.map(\.date) == [at(3), at(2), at(1)])
    }

    @Test func recentlyPlayedFollowsTheLatestPlayOnEitherDevice() async {
        phone.library.recordPlay(song("a"), at: at(1))
        phone.library.recordPlay(song("b"), at: at(2))
        pad.library.recordPlay(song("a"), at: at(9))
        await sync(phone, at: 10)
        await sync(pad, at: 11)

        #expect(pad.library.recent.map(\.id) == ["a", "b"])
    }

    @Test func aPlaylistEditedLaterWins() async {
        let list = phone.library.createPlaylist(named: "Old")
        await sync(phone, at: 1)
        await sync(pad, at: 2)
        pad.library.renamePlaylist(list.id, to: "Newer")
        await sync(pad, at: 3)
        await sync(phone, at: 4)

        #expect(phone.library.userPlaylists.map(\.name) == ["Newer"])
    }

    @Test func aNoteIsKeptWhenOnlyOneDeviceHasIt() async {
        phone.library.saveMoment(video("v"), at: 30, quote: "q")
        await sync(phone, at: 1)
        await sync(pad, at: 2)
        let id = pad.library.savedMoments[0].id
        pad.library.setNote("worth a second look", for: id)
        await sync(pad, at: 3)
        await sync(phone, at: 4)

        #expect(phone.library.savedMoments.first?.note == "worth a second look")
    }

    @Test func clearingHistoryOnOneClearsItOnTheOther() async {
        phone.library.recordPlay(song("a"), at: at(1))
        phone.library.recordWatch(video("v"))
        await sync(phone, at: 2)
        await sync(pad, at: 3)
        #expect(pad.library.history.count == 1)

        phone.library.clearHistory()
        await sync(phone, at: 4)
        await sync(pad, at: 5)

        #expect(pad.library.history.isEmpty)
        #expect(pad.library.watched.isEmpty)
    }

    @Test func theLibraryIsSavedBesideItBeforeTheFirstMerge() async throws {
        phone.library.setLiked(song("a"), true)
        await sync(phone, at: 1)
        let backup = try #require(phone.library.directory).appending(path: "Before iCloud Sync.json")
        #expect(FileManager.default.fileExists(atPath: backup.path))

        // Restoring it brings back what was there.
        let other = Library(directory: nil)
        try other.restore(from: Data(contentsOf: backup))
        #expect(other.isLiked(song("a")))
    }

    @Test func aMergeLeavesWhatTheListenerAskedNotToHearInPlace() async {
        pad.library.hide(song("x"))
        pad.library.hide(artist: ArtistRef(id: "UC1", name: "Someone"))
        await sync(pad, at: 1)
        await sync(phone, at: 2)

        #expect(phone.library.isHidden(song("x")))
        #expect(phone.library.isHidden(artist: ArtistRef(id: "UC1", name: "Someone")))
    }
}

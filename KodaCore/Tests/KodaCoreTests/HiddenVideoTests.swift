import Foundation
import Testing
@testable import KodaCore

@MainActor @Suite struct HiddenVideoTests {
    private let anatoly = ChannelRef(id: "UC1", name: "ANATOLY")
    private func video(_ id: String, _ channel: ChannelRef?) -> Video { Video(id: id, title: id, channel: channel) }

    @Test func aHiddenVideoIsHiddenAndItsNeighboursAreNot() {
        var hidden = NotInterested()
        hidden.videos = [video("a", anatoly)]
        #expect(hidden.hides(video("a", nil)))
        #expect(!hidden.hides(video("b", anatoly)))
        #expect(!hidden.isEmpty)
    }

    @Test func aHiddenChannelHidesItsVideosByIdOrByName() {
        var hidden = NotInterested()
        hidden.channels = [anatoly]
        #expect(hidden.hides(video("x", ChannelRef(id: "UC1", name: "Renamed"))))
        #expect(hidden.hides(video("y", ChannelRef(id: nil, name: "anatoly"))))
        #expect(!hidden.hides(video("z", ChannelRef(id: "UC2", name: "ANATOLY"))))
        #expect(!hidden.hides(video("w", nil)))
    }

    @Test func libraryHidesOffersAndRestores() {
        let library = Library(directory: nil)
        let feed = [video("a", anatoly), video("b", ChannelRef(id: "UC2", name: "Other")), video("c", anatoly)]
        library.hide(feed[0])
        #expect(library.offerable(feed).map(\.id) == ["b", "c"])
        library.hide(channel: anatoly)
        #expect(library.offerable(feed).map(\.id) == ["b"])
        library.hide(channel: anatoly)
        #expect(library.notInterested.channels.count == 1)
        library.unhide(channel: ChannelRef(id: "UC1", name: "x"))
        library.unhide(feed[0])
        #expect(library.offerable(feed).count == 3)
        #expect(library.notInterested.isEmpty)
    }

    @Test func whatWasSavedBeforeVideosCouldBeHiddenStillLoads() throws {
        let old = #"{"songs":[],"artists":[]}"#.data(using: .utf8)!
        let loaded = try JSONDecoder().decode(NotInterested.self, from: old)
        #expect(loaded.isEmpty)
        var hidden = NotInterested()
        hidden.videos = [video("a", anatoly)]
        hidden.channels = [anatoly]
        let again = try JSONDecoder().decode(NotInterested.self, from: JSONEncoder().encode(hidden))
        #expect(again.videos.map(\.id) == ["a"] && again.channels == [anatoly])
    }
}

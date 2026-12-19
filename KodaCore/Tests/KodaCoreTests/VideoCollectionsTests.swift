import Foundation
import Testing
@testable import KodaCore

private func temp() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "koda-collections-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func at(_ minutes: Double) -> Date { Date(timeIntervalSince1970: 1_800_000_000 + minutes * 60) }

@MainActor
@Suite struct VideoCollectionsTests {
    private func library() throws -> Library { Library(directory: try temp()) }
    private func video(_ id: String, minutes: Double? = nil) -> Video { Video(id: id, title: id, duration: minutes.map { $0 * 60 }) }

    @Test func aPlaylistKeepsEachVideoOnceInTheOrderAdded() throws {
        let library = try library()
        let playlist = library.createVideoPlaylist(named: " Study queue ", videos: [video("a"), video("b"), video("a")])
        #expect(playlist.name == "Study queue")
        #expect(library.videoPlaylist(playlist.id)?.videos.map(\.id) == ["a", "b"])
        library.toggle(video("c"), inVideoPlaylist: playlist.id)
        library.toggle(video("a"), inVideoPlaylist: playlist.id)
        #expect(library.videoPlaylist(playlist.id)?.videos.map(\.id) == ["b", "c"])
        #expect(library.isInVideoPlaylist("c", playlist.id))
        #expect(!library.isInVideoPlaylist("a", playlist.id))
    }

    @Test func playlistsCanBeRenamedReorderedAndDeleted() throws {
        let library = try library()
        let playlist = library.createVideoPlaylist(named: "P", videos: [video("a"), video("b"), video("c")])
        library.renameVideoPlaylist(playlist.id, to: "  ")
        #expect(library.videoPlaylist(playlist.id)?.name == "P")
        library.renameVideoPlaylist(playlist.id, to: "Road trip")
        library.moveVideos(fromOffsets: IndexSet(integer: 0), toOffset: 3, inVideoPlaylist: playlist.id)
        #expect(library.videoPlaylist(playlist.id)?.videos.map(\.id) == ["b", "c", "a"])
        library.remove(videoId: "c", fromVideoPlaylist: playlist.id)
        #expect(library.videoPlaylist(playlist.id)?.videos.map(\.id) == ["b", "a"])
        library.deleteVideoPlaylist(playlist.id)
        #expect(library.videoPlaylists.isEmpty)
    }

    @Test func starredChannelsLeadTheDirectoryOnceAndAreListedAToZ() throws {
        let library = try library()
        let channels = ["Zed", "Alpha", "Bravo", "Mike"].map { ChannelRef(id: "id-" + $0, name: $0) } + [ChannelRef(id: nil, name: "No Link")]
        #expect(ChannelRef.directory(channels, favorites: []).first?.letter == "A")

        library.toggleFavoriteChannel("id-Zed")
        library.toggleFavoriteChannel("id-Bravo")
        #expect(library.isFavoriteChannel("id-Zed"))
        #expect(!library.isFavoriteChannel(nil))
        let groups = ChannelRef.directory(channels, favorites: library.favoriteChannels)
        #expect(groups.map(\.letter) == [ChannelRef.favoritesLetter, "A", "M", "N"])
        #expect(groups[0].channels.map(\.name) == ["Bravo", "Zed"])
        #expect(groups.dropFirst().flatMap(\.channels).map(\.name) == ["Alpha", "Mike", "No Link"])

        library.toggleFavoriteChannel("id-Zed")
        #expect(!library.isFavoriteChannel("id-Zed"))
        #expect(ChannelRef.directory(channels, favorites: ["gone"]).first?.letter == "A")
    }

    @Test func aVideoSetAsideComesBackWhenRestored() throws {
        let library = try library()
        library.setAside(video("a"), at: at(1))
        library.setAside(video("a"), at: at(2))
        #expect(library.setAside.count == 1)
        #expect(library.isSetAside("a"))
        library.restore(setAside: "a")
        #expect(!library.isSetAside("a"))
    }

    @Test func aSmartListAsksForTopicLengthAndWhetherItWasWatched() {
        let list = SmartList(name: "Quick business", topics: ["Business"], maxMinutes: 20, unwatchedOnly: true)
        let digest = VideoDigest(summary: "S", topic: "Business")
        #expect(list.includes(video("a", minutes: 12), digest: digest, watched: false))
        #expect(!list.includes(video("a", minutes: 12), digest: digest, watched: true))
        #expect(!list.includes(video("a", minutes: 25), digest: digest, watched: false))
        #expect(!list.includes(video("a", minutes: 12), digest: VideoDigest(summary: "S", topic: "History"), watched: false))
        #expect(!list.includes(video("a", minutes: 12), digest: nil, watched: false))
        #expect(!list.includes(video("a"), digest: digest, watched: false))
        #expect(list.criteria == "Business · unwatched · under 20 min")
    }

    @Test func aListOfVideosWithoutASummaryTakesOnlyThoseNeverSummarized() {
        let list = SmartList(name: "Not summarized", withoutSummary: true)
        #expect(list.includes(video("a"), digest: nil, watched: true))
        #expect(!list.includes(video("a"), digest: VideoDigest(summary: "", topic: "Music"), watched: false))
        #expect(!list.includes(video("a"), digest: VideoDigest(summary: "S", topic: "Money"), watched: false))
        #expect(SmartList(name: "All").criteria == "Every video read")
        #expect(SmartList(name: "Deep", minMinutes: 45).criteria == "over 45 min")
    }

    @Test func aSmartListIsSavedOnceAndEditedInPlace() throws {
        let library = try library()
        var list = SmartList(name: "A", topics: ["Money"])
        library.save(smartList: list)
        list.name = "B"
        library.save(smartList: list)
        #expect(library.smartLists.map(\.name) == ["B"])
        library.deleteSmartList(list.id)
        #expect(library.smartLists.isEmpty)
    }

    @Test func aLibraryKeptBeforeTheseExistedStillLoads() throws {
        let data = Data(#"{"liked":[]}"#.utf8)
        let snapshot = try JSONDecoder().decode(Library.Snapshot.self, from: data)
        #expect(snapshot.videoPlaylists.isEmpty)
        #expect(snapshot.smartLists.isEmpty)
        #expect(snapshot.setAside.isEmpty)
    }

    @Test func resurfacingTakesOldUnwatchedVideosWithSummariesFirst() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let old = now.addingTimeInterval(-30 * 24 * 3600), recent = now.addingTimeInterval(-3 * 24 * 3600)
        let kept: [(video: Video, added: Date)] = [(video("a"), old), (video("b"), old.addingTimeInterval(60)), (video("c"), recent),
                                                  (video("d"), old.addingTimeInterval(120)), (video("e"), old.addingTimeInterval(180))]
        let picked = Resurface.pick(from: kept, watched: ["d"], setAside: ["e"], summarized: ["b", "c"], now: now)
        // c is too new, d was watched, e was set aside, a has no summary while b has one.
        #expect(picked.map(\.id) == ["b"])
        let none = Resurface.pick(from: kept, watched: ["d"], setAside: ["e"], summarized: [], now: now)
        #expect(Set(none.map(\.id)) == ["a", "b"])
        #expect(Resurface.pick(from: [], watched: [], setAside: [], summarized: [], now: now).isEmpty)
    }

    @Test func theLibrarySearchFindsEveryWordInTitlesSummariesAndMoments() {
        let a = Video(id: "a", title: "Why Money Loses Value", channel: ChannelRef(id: nil, name: "Économie Claire"))
        let b = Video(id: "b", title: "A walk in Lisbon")
        let digests = ["b": VideoDigest(summary: "Rents and inflation in Portugal.", topic: "Travel",
                                        points: [.init(start: 10, text: "The housing market")])]
        #expect(VideoLibrarySearch.videos(matching: "money value", in: [a, b], digests: digests).map(\.id) == ["a"])
        #expect(VideoLibrarySearch.videos(matching: "ECONOMIE", in: [a, b], digests: digests).map(\.id) == ["a"])
        #expect(VideoLibrarySearch.videos(matching: "inflation lisbon", in: [a, b], digests: digests).map(\.id) == ["b"])
        #expect(VideoLibrarySearch.videos(matching: "housing", in: [a, b], digests: digests).map(\.id) == ["b"])
        #expect(VideoLibrarySearch.videos(matching: "money lisbon", in: [a, b], digests: digests).isEmpty)
        #expect(VideoLibrarySearch.videos(matching: "  ", in: [a, b], digests: digests).isEmpty)
        let moments = [SavedMoment(video: a, start: 5, quote: "printing more money", note: "key idea"), SavedMoment(video: b, start: 9, quote: "x")]
        #expect(VideoLibrarySearch.moments(matching: "printing", in: moments).count == 1)
        #expect(VideoLibrarySearch.moments(matching: "lisbon", in: moments).count == 1)
        #expect(VideoLibrarySearch.moments(matching: "nothing here", in: moments).isEmpty)
    }

    @Test func insightsAddUpTimePlayedByTopicAndChannel() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func v(_ id: String, _ channel: String?) -> Video { Video(id: id, title: id, channel: channel.map { ChannelRef(id: nil, name: $0) }, duration: 1000) }
        let watched = [v("a", "One"), v("b", "One"), v("c", "Two"), v("d", nil)]
        let progress = ["a": VideoProgress(position: 600, duration: 1000, updated: now.addingTimeInterval(-86_400)),
                        "b": VideoProgress(position: 5000, duration: 1000, updated: now.addingTimeInterval(-90 * 86_400)),
                        "c": VideoProgress(position: 100, duration: 1000)]
        let digests = ["a": VideoDigest(summary: "s", topic: "Money"), "b": VideoDigest(summary: "s", topic: "Money"),
                       "c": VideoDigest(summary: "s", topic: "History")]
        let insights = VideoInsights.make(watched: watched, progress: progress, digests: digests, now: now)
        #expect(insights.videosWatched == 4)
        // A position past the end counts as the whole video.
        #expect(insights.totalSeconds == 600 + 1000 + 100)
        #expect(insights.recentSeconds == 600)
        #expect(insights.topics.map(\.name) == ["Money", "History"])
        #expect(insights.topics.first?.videos == 2)
        #expect(insights.channels.map(\.name) == ["One", "Two"])
        #expect(insights.channels.first?.seconds == 1600)
        #expect(insights.withoutTopic == 1)
        #expect(VideoInsights.make(watched: [], progress: [:], digests: [:]) == VideoInsights())
    }

    @Test func theNotesFolderHasOneSafelyNamedFilePerVideoInItsTopic() {
        func entry(_ id: String, _ title: String, _ topic: String?) -> NotesFolder.Entry {
            .init(video: Video(id: id, title: title), topic: topic, markdown: "# \(title)")
        }
        let files = NotesFolder.files(for: [entry("1", "Why: money/loses value?", "Business"), entry("2", "Why money loses value", "Business"),
                                            entry("3", "Same", "Business"), entry("4", "Same", "Business"), entry("5", "  ...  ", nil)])
        #expect(files.map(\.path) == ["Business/Why money loses value.md", "Business/Why money loses value (2).md",
                                      "Business/Same.md", "Business/Same (4).md", "Unsorted/Video.md"])
        #expect(files.first?.text == "# Why: money/loses value?")
        #expect(NotesFolder.safeName(String(repeating: "a", count: 200), fallback: "x").count == 80)
    }

    @Test func theKeptVideosAreListedNewestFirst() throws {
        let directory = try temp()
        TranscriptIndex.save(IndexedTranscript(video: video("old"), passages: [.init(start: 0, text: "hello there")]), in: directory)
        var newer = IndexedTranscript(video: video("new"), passages: [])
        newer.added = Date().addingTimeInterval(60)
        TranscriptIndex.save(newer, in: directory)
        #expect(TranscriptIndex.kept(in: directory).map(\.video.id) == ["new", "old"])
    }
}

/// Playlists, smart lists and what was set aside, between two devices.
@MainActor
@Suite struct VideoCollectionsSyncTests {
    @Test func playlistsSmartListsAndSetAsideReachTheOtherDevice() async throws {
        let folder = try temp()
        let phone = Library(directory: try temp()), pad = Library(directory: try temp())
        phone.deviceName = "phone"
        pad.deviceName = "pad"
        let phoneSync = LibrarySync(library: phone, deviceID: "phone"), padSync = LibrarySync(library: pad, deviceID: "pad")

        let playlist = phone.createVideoPlaylist(named: "Study", videos: [Video(id: "a", title: "a")])
        phone.save(smartList: SmartList(name: "Quick", maxMinutes: 20))
        phone.setAside(Video(id: "z", title: "z"))
        await phoneSync.sync(in: folder, now: at(1))
        await padSync.sync(in: folder, now: at(2))
        #expect(pad.videoPlaylists.map(\.name) == ["Study"])
        #expect(pad.smartLists.map(\.name) == ["Quick"])
        #expect(pad.isSetAside("z"))
        phone.toggleFavoriteChannel("UC1")
        await phoneSync.sync(in: folder, now: at(3))
        await padSync.sync(in: folder, now: at(4))
        #expect(pad.favoriteChannels == ["UC1"])
        pad.toggleFavoriteChannel("UC1")
        await padSync.sync(in: folder, now: at(5))
        await phoneSync.sync(in: folder, now: at(6))
        #expect(phone.favoriteChannels.isEmpty)

        // The newer edit of a playlist wins; a removal reaches the other device.
        pad.toggle(Video(id: "b", title: "b"), inVideoPlaylist: playlist.id)
        pad.restore(setAside: "z")
        await padSync.sync(in: folder, now: at(10))
        await phoneSync.sync(in: folder, now: at(11))
        #expect(phone.videoPlaylist(playlist.id)?.videos.map(\.id) == ["a", "b"])
        #expect(!phone.isSetAside("z"))
    }
}

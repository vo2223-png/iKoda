import Foundation
import Testing
@testable import KodaCore

@Suite struct HistoryArchiveTests {
    private func entry(_ id: String, _ title: String = "T", day: Int) -> HistoryArchive.Entry {
        .init(id: id, title: title, date: Date(timeIntervalSince1970: Double(day) * 86_400))
    }

    @Test func mergeKeepsOneEntryPerVideoWithItsLatestDate() {
        var archive = HistoryArchive()
        #expect(archive.merge([entry("a", day: 1), entry("b", day: 3), entry("a", day: 5)]) == 2)
        #expect(archive.entries.map(\.id) == ["a", "b"])
        #expect(archive.merge([entry("b", day: 9), entry("c", day: 2)]) == 1)
        #expect(archive.entries.map(\.id) == ["b", "a", "c"])
        #expect(archive.entries.first?.date == Date(timeIntervalSince1970: 9 * 86_400))
    }

    @Test func importIntoAFolderAddsAndSurvivesAReload() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "koda-archive-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let json = #"[{"title":"Watched Cats","titleUrl":"https://www.youtube.com/watch?v=aaaaaaaaaaa","time":"2024-05-01T10:15:30.123Z","subtitles":[{"name":"Cat Co","url":"https://www.youtube.com/channel/UCcat"}]}]"#
        let first = try HistoryArchive.importTakeout(Data(json.utf8), into: dir)
        #expect(first.added == 1 && first.total == 1 && first.skipped == 0)
        let again = try HistoryArchive.importTakeout(Data(json.utf8), into: dir)
        #expect(again.added == 0 && again.total == 1)
        let loaded = HistoryArchive.load(from: dir)
        #expect(loaded.entries.first?.title == "Cats")
        #expect(loaded.entries.first?.video.channel?.id == "UCcat")
        HistoryArchive.remove(from: dir)
        #expect(HistoryArchive.load(from: dir).entries.isEmpty)
    }
}

@Suite struct TakeoutHistoryTests {
    @Test func readsWatchesAndSkipsWhatIsNoVideo() throws {
        let json = """
        [
         {"header":"YouTube","title":"Watched Never Gonna Give You Up","titleUrl":"https://www.youtube.com/watch?v=dQw4w9WgXcQ",
          "subtitles":[{"name":"Rick Astley","url":"https://www.youtube.com/channel/UCuAXFkgsw1L7xaCfnd5JJOw"}],
          "time":"2024-05-01T10:15:30.123Z","products":["YouTube"]},
         {"header":"YouTube","title":"Watched a video that has been removed","description":"x","time":"2024-04-01T10:15:30Z"},
         {"header":"YouTube Music","title":"Watched A Song","titleUrl":"https://music.youtube.com/watch?v=bbbbbbbbbbb","time":"2024-04-02T10:15:30Z"},
         {"header":"YouTube","title":"Viewed a post","titleUrl":"https://www.youtube.com/post/Ugkx","time":"2024-04-03T10:15:30Z"},
         {"header":"YouTube","title":"Watched Short thing","titleUrl":"https://www.youtube.com/shorts/ccccccccccc","time":"2024-04-04T10:15:30Z"},
         {"header":"YouTube","title":"Watched https://www.youtube.com/watch?v=ddddddddddd","titleUrl":"https://www.youtube.com/watch?v=ddddddddddd","time":"2024-04-05T10:15:30Z"},
         {"title":7,"titleUrl":"https://www.youtube.com/watch?v=eeeeeeeeeee","time":"2024-04-06T10:15:30Z"}
        ]
        """
        let result = try TakeoutHistory.parse(Data(json.utf8))
        #expect(result.entries.map(\.id) == ["dQw4w9WgXcQ", "ccccccccccc", "ddddddddddd"])
        #expect(result.entries[0].title == "Never Gonna Give You Up")
        #expect(result.entries[0].channel == "Rick Astley" && result.entries[0].channelID == "UCuAXFkgsw1L7xaCfnd5JJOw")
        #expect(result.entries[1].title == "Short thing")
        #expect(result.entries[2].title == "Unavailable video")
        #expect(result.skipped == 4)
        #expect(result.entries[0].date == ISO8601DateFormatter.fractional.date(from: "2024-05-01T10:15:30.123Z"))
    }

    @Test func findsTheWordingOfAnotherLanguageWhenThereAreEnoughTitles() throws {
        let items = (0..<25).map { n -> String in
            let id = String(format: "%011d", n)
            return #"{"title":"Angesehen: Video \#(n)","titleUrl":"https://www.youtube.com/watch?v=\#(id)","time":"2024-04-01T10:15:30Z"}"#
        }
        let result = try TakeoutHistory.parse(Data("[\(items.joined(separator: ","))]".utf8))
        #expect(result.entries.count == 25)
        #expect(result.entries[3].title == "Video 3")
    }

    @Test func wordingWithoutAColonEndsAtTheLastSharedSpace() throws {
        let names = ["Chats", "Chiens", "Cuisine", "Cinéma", "Cosmos", "Jazz", "Rome", "Peinture", "Maths", "Foot",
                     "Rugby", "Tennis", "Voiles", "Sel", "Pain", "Vin", "Thé", "Café", "Lait", "Riz"]
        let items = names.enumerated().map { n, name in
            #"{"title":"Vous avez regardé \#(name)","titleUrl":"https://www.youtube.com/watch?v=\#(String(format: "%011d", n))","time":"2024-04-01T10:15:30Z"}"#
        }
        let result = try TakeoutHistory.parse(Data("[\(items.joined(separator: ","))]".utf8))
        #expect(result.entries.map(\.title) == names)
    }

    @Test func aFileThatIsNoHistoryIsRefused() {
        #expect(throws: TakeoutHistory.ReadError.self) { try TakeoutHistory.parse(Data("{}".utf8)) }
        #expect(throws: TakeoutHistory.ReadError.self) { try TakeoutHistory.parse(Data("not json".utf8)) }
    }

    @Test func theSummaryReadsInPlainWords() {
        let from = Date(timeIntervalSince1970: 1_600_000_000), to = Date(timeIntervalSince1970: 1_700_000_000)
        let text = HistoryArchive.ImportSummary(added: 2, total: 5, skipped: 1, from: from, to: to).sentence
        #expect(text.hasPrefix("Added 2 videos."))
        #expect(text.contains("holds 5"))
        #expect(text.contains("1 entry named no video"))
        #expect(HistoryArchive.ImportSummary(added: 0, total: 5, skipped: 0, from: from, to: to).sentence.hasPrefix("Nothing new"))
    }

    @Test func channelsMatchByIdThenByName() {
        #expect(ChannelRef(id: "UC1", name: "A").isSame(as: ChannelRef(id: "UC1", name: "Other")))
        #expect(!ChannelRef(id: "UC1", name: "A").isSame(as: ChannelRef(id: "UC2", name: "A")))
        #expect(ChannelRef(id: nil, name: "Écoute").isSame(as: ChannelRef(id: "UC9", name: "ecoute")))
    }
}

private extension ISO8601DateFormatter {
    static var fractional: ISO8601DateFormatter {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }
}

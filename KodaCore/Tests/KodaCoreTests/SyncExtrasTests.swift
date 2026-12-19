import Foundation
import Testing
@testable import KodaCore

private func temp() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "koda-extras-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func at(_ minutes: Double) -> Date { Date(timeIntervalSince1970: 1_800_000_000 + minutes * 60) }

/// The text an AI made, carried between devices.
@Suite struct AISyncTests {
    @Test func theNewerTextWinsAndOneDeviceHasIsAddedToTheOther() throws {
        let folder = try temp(), phone = try temp(), pad = try temp()
        VideoDigestStore.save(["a": VideoDigest(summary: "phone a", topic: "Money", made: at(1))], in: phone)
        CommentInsightStore.replace(with: ["a": StoredInsight(text: "phone insight", made: at(1))], in: phone)
        #expect(!AISync.sync(directory: phone, folder: folder, device: "phone"))

        VideoDigestStore.save(["a": VideoDigest(summary: "pad a", topic: "Money", made: at(5)),
                               "b": VideoDigest(summary: "pad b", topic: "Health", made: at(2))], in: pad)
        ChapterSummaryStore.save(["b": ChapterSummaries(starts: [0, 60], lines: ["one", "two"], made: at(3))], in: pad)
        #expect(AISync.sync(directory: pad, folder: folder, device: "pad"))
        #expect(CommentInsightStore.load("a", in: pad) == "phone insight")
        #expect(VideoDigestStore.load(in: pad)["a"]?.summary == "pad a")

        #expect(AISync.sync(directory: phone, folder: folder, device: "phone"))
        let kept = VideoDigestStore.load(in: phone)
        #expect(kept["a"]?.summary == "pad a")
        #expect(kept["b"]?.summary == "pad b")
        #expect(ChapterSummaryStore.load(in: phone)["b"]?.lines == ["one", "two"])
        // Nothing left to bring: a second round changes nothing.
        #expect(!AISync.sync(directory: phone, folder: folder, device: "phone"))
    }

    @Test func clearingNothingHereRemovesWhatTheOtherDeviceKept() throws {
        let folder = try temp(), phone = try temp(), pad = try temp()
        VideoDigestStore.save(["a": VideoDigest(summary: "kept", topic: "Money", made: at(1))], in: phone)
        AISync.sync(directory: phone, folder: folder, device: "phone")
        AISync.sync(directory: pad, folder: folder, device: "pad")
        VideoDigestStore.clear(in: pad)
        AISync.sync(directory: pad, folder: folder, device: "pad")
        #expect(VideoDigestStore.load(in: pad)["a"]?.summary == "kept")
    }

    @Test func insightsKeptBeforeTheyHadDatesAreTheOldest() throws {
        let directory = try temp()
        try JSONEncoder().encode(["v": "old text"]).write(to: directory.appending(path: "CommentInsights.json"))
        #expect(CommentInsightStore.entries(in: directory)["v"]?.made == .distantPast)
        CommentInsightStore.save("new text", for: "v", in: directory)
        #expect(CommentInsightStore.load("v", in: directory) == "new text")
        #expect(CommentInsightStore.entries(in: directory)["v"]!.made > .distantPast)
    }
}

/// Settings chosen on one device, on the others.
@Suite struct SettingsSyncTests {
    private func file(_ device: String, _ values: [String: SettingValue], _ minutes: Double) -> SettingsFile {
        SettingsFile(device: device, values: values, stamps: values.mapValues { _ in at(minutes) })
    }

    @Test func aDeviceNeverTouchedTakesTheOthersChoices() {
        let result = SettingsSync.merge(current: [:], ledger: SettingsLedger(),
                                        remotes: [file("phone", ["koda.theme": .string("cocoa"), "koda.lyrics.motion": .bool(false)], 1)], now: at(2))
        #expect(result.apply == ["koda.theme": .string("cocoa"), "koda.lyrics.motion": .bool(false)])
    }

    @Test func theNewestChangeOfEachSettingWins() {
        var ledger = SettingsLedger()
        ledger.values = ["koda.theme": .string("cocoa")]
        ledger.stamps = ["koda.theme": at(1)]
        // Changed here after the last sync: this device's choice is the newest.
        let mine = SettingsSync.merge(current: ["koda.theme": .string("emberAsh")], ledger: ledger,
                                      remotes: [file("phone", ["koda.theme": .string("softUmber")], 3)], now: at(5))
        #expect(mine.apply.isEmpty)
        #expect(mine.ledger.values["koda.theme"] == .string("emberAsh"))
        // Changed there later than anything here.
        let theirs = SettingsSync.merge(current: ["koda.theme": .string("cocoa")], ledger: ledger,
                                        remotes: [file("phone", ["koda.theme": .string("softUmber")], 3)], now: at(5))
        #expect(theirs.apply == ["koda.theme": .string("softUmber")])
    }

    @Test func aValueTheDeviceAlreadyHasIsNotAppliedAgain() {
        let result = SettingsSync.merge(current: ["koda.theme": .string("cocoa")], ledger: SettingsLedger(),
                                        remotes: [file("phone", ["koda.theme": .string("cocoa")], 9)], now: at(2))
        #expect(result.apply.isEmpty)
    }

    @Test func settingsKeepTheirKindThroughTheDefaults() {
        #expect(SettingValue(true) == .bool(true))
        #expect(SettingValue(10) == .int(10))
        #expect(SettingValue(0.85) == .double(0.85))
        #expect(SettingValue("x") == .string("x"))
        #expect(SettingValue(["a", "b"]) == .strings(["a", "b"]))
        #expect(SettingValue(["k": "v"]) == .map(["k": "v"]))
        #expect(SettingValue(nil) == nil)
    }

    @Test func filesCarryThemBetweenDevices() throws {
        let folder = try temp()
        let phone = SettingsSync.sync(current: ["koda.theme": .string("cocoa")], ledger: SettingsLedger(), folder: folder, device: "phone", now: at(1))
        #expect(phone.apply.isEmpty)
        let pad = SettingsSync.sync(current: [:], ledger: SettingsLedger(), folder: folder, device: "pad", now: at(2))
        #expect(pad.apply == ["koda.theme": .string("cocoa")])
    }
}

/// Transcripts read once, on every device.
@Suite struct TranscriptShareTests {
    private func transcript(_ id: String, _ words: String...) -> IndexedTranscript {
        IndexedTranscript(video: Video(id: id, title: "Video \(id)"), passages: words.enumerated().map { .init(start: Double($0.offset) * 10, text: $0.element) })
    }

    @Test func aTranscriptReadOnOneDeviceIsTakenByTheOther() throws {
        let folder = try temp(), phone = try temp(), pad = try temp()
        TranscriptIndex.save(transcript("aaaaaaaaaaa", "hello there", "second passage"), in: phone)
        TranscriptIndex.save(IndexedTranscript(video: Video(id: "bbbbbbbbbbb", title: "No captions"), passages: []), in: phone)
        #expect(TranscriptShare.export(from: phone, to: folder, device: "phone") == 2)

        let taken = TranscriptShare.importShared(["aaaaaaaaaaa", "bbbbbbbbbbb", "ccccccccccc"], from: folder, except: "pad", into: pad)
        #expect(taken == ["aaaaaaaaaaa", "bbbbbbbbbbb"])
        #expect(TranscriptIndex.passages(of: "aaaaaaaaaaa", in: pad)?.map(\.text) == ["hello there", "second passage"])
        #expect(TranscriptIndex.passages(of: "bbbbbbbbbbb", in: pad) == [])
        #expect(TranscriptIndex.video("aaaaaaaaaaa", in: pad)?.title == "Video aaaaaaaaaaa")
    }

    @Test func aDeviceTakesOnlyWhatWasAskedFor() throws {
        let folder = try temp(), phone = try temp(), pad = try temp()
        TranscriptIndex.save(transcript("aaaaaaaaaaa", "one"), in: phone)
        TranscriptIndex.save(transcript("bbbbbbbbbbb", "two"), in: phone)
        TranscriptShare.export(from: phone, to: folder, device: "phone")
        let taken = TranscriptShare.importShared(["bbbbbbbbbbb"], from: folder, except: "pad", into: pad)
        #expect(taken == ["bbbbbbbbbbb"])
        #expect(TranscriptIndex.indexedIds(in: pad) == ["bbbbbbbbbbb"])
        // And never its own files.
        #expect(TranscriptShare.importShared(["aaaaaaaaaaa"], from: folder, except: "phone", into: phone).isEmpty)
    }

    @Test func aTranscriptSomeoneSharesIsNotSharedTwice() throws {
        let folder = try temp(), phone = try temp(), pad = try temp()
        TranscriptIndex.save(transcript("aaaaaaaaaaa", "one"), in: phone)
        TranscriptShare.export(from: phone, to: folder, device: "phone")
        TranscriptShare.importShared(["aaaaaaaaaaa"], from: folder, except: "pad", into: pad)
        #expect(TranscriptShare.export(from: pad, to: folder, device: "pad") == 0)
        #expect(TranscriptShare.export(from: phone, to: folder, device: "phone") == 0)
    }

    @Test func clearingTheIndexClearsWhatThisDeviceShared() throws {
        let folder = try temp(), phone = try temp(), pad = try temp()
        TranscriptIndex.save(transcript("aaaaaaaaaaa", "one"), in: phone)
        TranscriptIndex.save(transcript("bbbbbbbbbbb", "two"), in: phone)
        TranscriptShare.export(from: phone, to: folder, device: "phone")
        TranscriptIndex.remove("aaaaaaaaaaa", in: phone)
        TranscriptShare.export(from: phone, to: folder, device: "phone")
        let taken = TranscriptShare.importShared(["aaaaaaaaaaa", "bbbbbbbbbbb"], from: folder, except: "pad", into: pad)
        #expect(taken == ["bbbbbbbbbbb"])
    }
}

/// Where a video was left, and the library as it was on an earlier day.
@MainActor
@Suite struct SyncGapTests {
    private struct Device {
        let library: Library
        let sync: LibrarySync
    }

    private let folder: URL
    private let phone: Device
    private let pad: Device

    init() throws {
        folder = try temp()
        func device(_ name: String) throws -> Device {
            let library = Library(directory: try temp())
            library.deviceName = name
            return Device(library: library, sync: LibrarySync(library: library, deviceID: name))
        }
        phone = try device("phone")
        pad = try device("pad")
    }

    private func song(_ id: String) -> Song { Song(id: id, title: id, artistLine: "A") }

    private func sync(_ device: Device, at minutes: Double) async { await device.sync.sync(in: folder, now: at(minutes)) }

    @Test func aLikeRemovedAndAddedAgainBetweenSyncsSurvivesTheOthersRemoval() async {
        phone.library.setLiked(song("a"), true)
        await sync(phone, at: 1)
        await sync(pad, at: 2)
        #expect(pad.library.isLiked(song("a")))

        pad.library.setLiked(song("a"), false)
        await sync(pad, at: 6)

        phone.library.setLiked(song("a"), false)
        phone.sync.noteNow(now: at(7))
        phone.library.setLiked(song("a"), true)
        phone.sync.noteNow(now: at(8))
        await sync(phone, at: 9)
        #expect(phone.library.isLiked(song("a")))
        await sync(pad, at: 10)
        #expect(pad.library.isLiked(song("a")))
    }

    @Test func aVideoIsContinuedWhereItWasLeftLast() async {
        let video = Video(id: "v", title: "v")
        phone.library.recordWatch(video)
        phone.library.setProgress(300, of: 1000, for: "v")
        await sync(phone, at: 1)
        await sync(pad, at: 2)
        #expect(pad.library.videoProgress["v"]?.position == 300)
        #expect(pad.library.videoProgress["v"]?.device == "phone")

        // Watched again on the pad, from nearer the start: that is where it was left last.
        pad.library.setProgress(120, of: 1000, for: "v")
        await sync(pad, at: 3)
        await sync(phone, at: 4)
        #expect(phone.library.videoProgress["v"]?.position == 120)
        #expect(phone.library.videoProgress["v"]?.device == "pad")
    }

    @Test func progressKeptBeforeItHadDatesStillTakesTheFurtherOne() {
        var older = VideoProgress(position: 100, duration: 1000)
        older.device = nil
        #expect(older.updated == nil)
        let decoded = try? JSONDecoder().decode(VideoProgress.self, from: Data(#"{"position":50,"duration":900}"#.utf8))
        #expect(decoded?.position == 50)
        #expect(decoded?.device == nil)
    }

    @Test func aCopyIsKeptEachDayForAWeekAndOneCanBePutBack() async throws {
        for day in 0..<9 {
            phone.library.setLiked(song("s\(day)"), true)
            await sync(phone, at: Double(day) * 1440 + 60)
        }
        let copies = phone.sync.datedBackups
        #expect(copies.count == LibrarySync.copiesKept)
        #expect(copies == copies.sorted { $0.date > $1.date })

        // The oldest kept was made before that day's merge, on day 2: it holds the likes of days 0 and 1 and
        // the one liked on day 2 before that day's sync.
        let oldest = try #require(copies.last)
        try phone.sync.restore(oldest)
        #expect(phone.library.isLiked(song("s0")))
        #expect(!phone.library.isLiked(song("s8")))
        #expect(phone.sync.status == .idle)
    }
}

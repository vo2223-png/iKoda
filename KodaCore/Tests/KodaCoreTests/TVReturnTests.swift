import Foundation
import Testing
@testable import KodaCore

@MainActor
@Suite struct TVReturnTests {
    private let a = Video(id: "aaa", title: "A", channel: ChannelRef(id: "UC1", name: "One"))
    private let b = Video(id: "bbb", title: "B", channel: ChannelRef(id: "UC1", name: "One"))
    private let c = Video(id: "ccc", title: "C", channel: ChannelRef(id: "UC1", name: "One"))

    @Test func anUpdateSaysWhenThePhoneLastHeardBack() throws {
        let key = TVLink.makeKey()
        let since = Date(timeIntervalSince1970: 1_700_000_000)
        let sealed = try TVLink.sealUpdate(PairingBundle(profiles: [], keys: [:], models: [:]), key: key, since: since)
        let request = try TVLink.openUpdateRequest(sealed, keys: [TVLink.makeKey(), key])
        #expect(request.since == since)
        #expect(request.key == key)
        let first = try TVLink.openUpdateRequest(try TVLink.sealUpdate(PairingBundle(profiles: [], keys: [:], models: [:]), key: key), keys: [key])
        #expect(first.since == nil)
    }

    @Test func thePhoneOpensWhatTheTVSealed() throws {
        let key = TVLink.makeKey()
        let id = UUID()
        let sealed = try TVLink.sealReturn([.init(id: id, library: Data([1, 2]), digests: ["aaa": VideoDigest(summary: "S", topic: "T")])], key: key)
        let opened = try TVLink.openReturn(sealed, key: key)
        #expect(opened.profiles.map(\.id) == [id])
        #expect(opened.profiles.first?.library == Data([1, 2]))
        #expect(opened.profiles.first?.digests["aaa"]?.summary == "S")
    }

    @Test func aReturnIsNotACommandAnUpdateOrAStrangersMessage() throws {
        let key = TVLink.makeKey()
        let sealed = try TVLink.sealReturn([], key: key)
        #expect(throws: TVLink.Failure.cannotOpen) { try TVLink.openReturn(sealed, key: TVLink.makeKey()) }
        #expect(throws: TVLink.Failure.cannotOpen) { try TVLink.open(sealed, keys: [key]) }
        #expect(throws: TVLink.Failure.cannotOpen) { try TVLink.openUpdate(sealed, keys: [key]) }
        let update = try TVLink.sealUpdate(PairingBundle(profiles: [], keys: [:], models: [:]), key: key)
        #expect(throws: TVLink.Failure.cannotOpen) { try TVLink.openReturn(update, key: key) }
        let old = try TVLink.sealReturn([], key: key, now: Date(timeIntervalSinceNow: -900))
        #expect(throws: TVLink.Failure.stale) { try TVLink.openReturn(old, key: key) }
    }

    @Test func aVideoWatchedOnTheTVIsWatchedOnThePhoneToo() throws {
        let phone = Library(directory: nil)
        phone.deviceName = "iPhone"
        phone.recordWatch(a)
        phone.setProgress(100, of: 1000, for: a.id)
        let tv = Library(directory: nil)
        tv.deviceName = "Apple TV"
        #expect(tv.merge(pairedData: try #require(phone.pairingData(device: "iPhone"))))

        let since = Date()
        tv.recordWatch(b)
        tv.setProgress(500, of: 2000, for: b.id)
        tv.setProgress(600, of: 1000, for: a.id)
        let data = try #require(tv.returnData(device: "Apple TV", since: since.addingTimeInterval(-1), played: [a.id, b.id]))
        #expect(phone.merge(pairedData: data))

        // The positions stay on the Apple TV: the phone learns only that the videos were watched.
        #expect(phone.videoProgress[a.id]?.position == 100)
        #expect(phone.videoProgress[b.id] == nil)
        #expect(phone.watched.map(\.id).contains(b.id))
    }

    @Test func whatThePhoneRemovedDoesNotComeBackFromTheTV() throws {
        let phone = Library(directory: nil)
        phone.deviceName = "iPhone"
        phone.recordWatch(a)
        phone.recordWatch(c)
        let tv = Library(directory: nil)
        tv.deviceName = "Apple TV"
        #expect(tv.merge(pairedData: try #require(phone.pairingData(device: "iPhone"))))
        phone.removeWatched(c.id)

        let since = Date()
        tv.recordWatch(b)
        tv.setProgress(30, of: 900, for: b.id)
        let data = try #require(tv.returnData(device: "Apple TV", since: since.addingTimeInterval(-1), played: [b.id]))
        #expect(phone.merge(pairedData: data))
        #expect(!phone.watched.map(\.id).contains(c.id))
        #expect(phone.watched.map(\.id).contains(b.id))
    }

    @Test func nothingDoneOnTheTVSinceMeansNothingIsReturned() throws {
        let tv = Library(directory: nil)
        tv.deviceName = "Apple TV"
        tv.recordWatch(a)
        tv.setProgress(40, of: 400, for: a.id)
        #expect(tv.returnData(device: "Apple TV", since: Date().addingTimeInterval(60), played: []) == nil)
        // Only what the Apple TV played is returned, not what came from the phone.
        let phone = Library(directory: nil)
        phone.deviceName = "iPhone"
        phone.recordWatch(b)
        phone.setProgress(10, of: 100, for: b.id)
        #expect(tv.merge(pairedData: try #require(phone.pairingData(device: "iPhone"))))
        let returned = try #require(tv.returnData(device: "Apple TV", since: .distantPast, played: [a.id]))
        let file = try JSONDecoder().decode(SyncFile.self, from: returned)
        #expect(file.snapshot.watched.map(\.id) == [a.id])
    }

    @Test func aMomentSavedOnTheTVReachesThePhone() throws {
        let phone = Library(directory: nil)
        let tv = Library(directory: nil)
        tv.deviceName = "Apple TV"
        let since = Date().addingTimeInterval(-1)
        tv.saveMoment(a, at: 90, quote: "Something said")
        let data = try #require(tv.returnData(device: "Apple TV", since: since, played: []))
        #expect(phone.merge(pairedData: data))
        #expect(phone.savedMoments.map(\.quote) == ["Something said"])
    }
}

@Suite struct SkimPlanTests {
    @Test func eachPointGetsAPassageUntilTheNextPoint() {
        let plan = SkimPlan(points: [60, 100, 600], duration: 1200)
        #expect(plan.segments == [56...220, 596...720])
        #expect(plan.total == 164 + 124)
    }

    @Test func passagesThatTouchAreOne() {
        let plan = SkimPlan(points: [10, 40, 70], duration: 100, longest: 120)
        #expect(plan.segments == [6...100])
    }

    @Test func sponsorPartsAreCutOutAndShortPiecesDropped() {
        let plan = SkimPlan(points: [100], duration: 1000, skipping: [130...170, 98...104])
        // 96...220 loses 98...104 and 130...170: 96...98 is too short, 104...130 and 170...220 stay.
        #expect(plan.segments == [104...130, 170...220])
    }

    @Test func pointsOutsideTheVideoAreIgnored() {
        #expect(SkimPlan(points: [-5, 5000], duration: 300).isEmpty)
        #expect(SkimPlan(points: [], duration: 300).isEmpty)
    }

    @Test func theStepFollowsWhereTheVideoIs() {
        let plan = SkimPlan(points: [60, 600], duration: 1200, longest: 60)
        #expect(plan.step(at: 70) == .play)
        #expect(plan.step(at: 56) == .play)
        #expect(plan.step(at: 10) == .jump(56))
        #expect(plan.step(at: 200) == .jump(596))
        #expect(plan.step(at: 700) == .finished)
    }
}

@Suite struct TranscriptWindowTests {
    @Test func onlyThePassagesNearAMomentRemain() {
        let track = CaptionTrack(id: ".en", languageCode: "en", name: "English", isAutoGenerated: false, url: URL(string: "https://example.com/t")!)
        let paragraphs = (0..<20).map { TranscriptParagraph(id: $0, start: Double($0) * 60, end: Double($0) * 60 + 50, words: []) }
        let transcript = Transcript(track: track, paragraphs: paragraphs, isWordTimed: false)
        let near = transcript.clipped(around: 600, before: 150, after: 30)
        #expect(near.paragraphs.map(\.id) == [8, 9, 10])
        #expect(transcript.clipped(around: 5000).paragraphs.isEmpty)
    }
}

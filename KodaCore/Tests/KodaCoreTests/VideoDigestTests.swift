import Foundation
import Synchronization
import Testing
@testable import KodaCore

struct VideoDigestTests {
    private typealias Passage = IndexedTranscript.Passage

    /// Replies with a fixed digest and keeps the prompts it was given.
    private final class Reply: ReadingModel, @unchecked Sendable {
        let sectionWords: Int
        let draft: DigestDraft
        let prompts = Mutex<[String]>([])
        let instructionsSeen = Mutex<[String]>([])
        var exceedsAbove = Int.max

        init(_ draft: DigestDraft, sectionWords: Int = 100_000) { self.draft = draft; self.sectionWords = sectionWords }

        func writes(_ language: Locale.Language) -> String { language.languageCode?.identifier == "sq" ? "Albanian" : "English" }
        func summary(_ prompt: String, instructions: String, onPartial: @Sendable (SummaryDraft) -> Void) async throws -> SummaryDraft { SummaryDraft() }
        func part(_ prompt: String, instructions: String) async throws -> SummaryDraft { SummaryDraft() }
        func overview(_ prompt: String, instructions: String, onPartial: @Sendable (String) -> Void) async throws -> String { "" }
        func notes(_ prompt: String, instructions: String) async throws -> [NoteDraft] { [] }
        func answer(_ prompt: String, instructions: String, onPartial: @Sendable (AnswerDraft) -> Void) async throws -> AnswerDraft { AnswerDraft() }
        func digest(_ prompt: String, instructions: String, topics: [String]) async throws -> DigestDraft {
            prompts.withLock { $0.append(prompt) }
            instructionsSeen.withLock { $0.append(instructions) }
            if prompt.split(separator: " ").count > exceedsAbove { throw ReadingError.contextExceeded }
            return draft
        }
    }

    private let video = Video(id: "abc", title: "Europe")
    private func passages(_ count: Int, words: Int = 10) -> [Passage] {
        (0..<count).map { i in Passage(start: TimeInterval(i * 10), text: "w\(i) " + (1..<words).map { "a\(i)_\($0)" }.joined(separator: " ")) }
    }

    @Test func keepsTheTopicAndSummaryTheModelWrote() async throws {
        let reader = Reply(DigestDraft(topic: "History", summary: "How geography shaped Europe. Rivals rose."))
        let digest = try #require(await VideoDigester.digest(of: video, passages: passages(3), reader: reader))
        #expect(digest.topic == "History")
        #expect(digest.summary == "How geography shaped Europe. Rivals rose.")
        #expect(reader.prompts.withLock { $0 }.first?.hasPrefix("Title: Europe") == true)
    }

    @Test func aTopicIsMatchedLooselyAndOneOutsideTheListBecomesOther() {
        #expect(VideoDigester.normalized(DigestDraft(topic: "money.", summary: "S"))?.topic == "Money")
        #expect(VideoDigester.normalized(DigestDraft(topic: "Gardening", summary: "S"))?.topic == "Other")
    }

    @Test func theSummaryIsOneLineAndEmptyMeansNoDigest() {
        #expect(VideoDigester.normalized(DigestDraft(topic: "Science", summary: " Roses\n need  sun. "))?.summary == "Roses need sun.")
        #expect(VideoDigester.normalized(DigestDraft(topic: "Science", summary: "  \n")) == nil)
    }

    @Test func aLongTranscriptIsSampledAcrossTheWholeVideo() {
        let all = passages(100)
        let text = VideoDigester.condensed(all, words: 200)
        #expect(text.contains("w0 "))
        #expect(text.contains("w99 ") || text.contains("w98 ") || text.contains("w97 "))
        #expect(text.split(separator: " ").count <= 210)
        #expect(VideoDigester.condensed(all, words: 10_000).split(separator: " ").count == 1000)
    }

    @Test func tooLargeAPromptIsRetriedWithLess() async throws {
        let reader = Reply(DigestDraft(topic: "Science", summary: "Ok."), sectionWords: 2000)
        reader.exceedsAbove = 600
        let digest = try await VideoDigester.digest(of: video, passages: passages(200), reader: reader)
        #expect(digest?.topic == "Science")
        #expect(reader.prompts.withLock { $0 }.count == 3)
    }

    @Test func theModelIsToldTheListenersLanguageAndGivenTheChannel() async throws {
        let reader = Reply(DigestDraft(topic: "History", summary: "Ok."))
        let video = Video(id: "abc", title: "Europe", channel: ChannelRef(id: "UC1", name: "Middle Nation"))
        _ = try await VideoDigester.digest(of: video, passages: passages(3), reader: reader, language: Locale.Language(identifier: "sq"))
        #expect(reader.instructionsSeen.withLock { $0 }.first?.contains("Write the summary in Albanian") == true)
        #expect(reader.prompts.withLock { $0 }.first?.contains("Channel: Middle Nation") == true)
    }

    @Test func lyricsAreFiledUnderMusicWithoutAskingTheModel() async throws {
        let reader = Reply(DigestDraft(topic: "History", summary: "Never used."))
        let lyrics = (0..<30).map { Passage(start: TimeInterval($0), text: "heat heat heat up here") }
        let digest = try #require(await VideoDigester.digest(of: video, passages: lyrics, reader: reader))
        #expect(digest.topic == "Music")
        #expect(digest.summary.isEmpty)
        #expect(reader.prompts.withLock { $0 }.isEmpty)
    }

    @Test func captionsOfOnlyMusicTagsAreMusicAndAFewWordsAreOther() {
        #expect(VideoDigester.silence(of: [Passage(start: 0, text: "[Music]"), Passage(start: 9, text: "[Music] oh")]) == "Music")
        #expect(VideoDigester.silence(of: [Passage(start: 0, text: "birds sing")]) == "Other")
        #expect(VideoDigester.silence(of: passages(20)) == nil)
    }

    @Test func aShortVideoTheModelCallsMusicKeepsNoSummaryButALongOneDoes() async throws {
        let reader = Reply(DigestDraft(topic: "Music", summary: "A band explains its new record."))
        let song = Video(id: "s", title: "Song", duration: 200)
        let interview = Video(id: "i", title: "Interview", duration: 3600)
        #expect(try await VideoDigester.digest(of: song, passages: passages(20), reader: reader)?.summary == "")
        // With no length on record, where the captions end stands in for it.
        #expect(try await VideoDigester.digest(of: Video(id: "n", title: "No length"), passages: passages(20), reader: reader)?.summary == "")
        #expect(try await VideoDigester.digest(of: interview, passages: passages(20), reader: reader)?.summary == "A band explains its new record.")
    }

    @Test func aFilterKeepsTheSubjectAndLengthAskedFor() {
        let short = Video(id: "a", title: "A", duration: 300)
        let long = Video(id: "b", title: "B", duration: 3000)
        let live = Video(id: "c", title: "C", duration: nil, isLive: true)
        let digests = ["a": VideoDigest(summary: "s", topic: "Money"), "b": VideoDigest(summary: "s", topic: "Money"), "c": VideoDigest(summary: "s", topic: "Health")]
        let all = [short, long, live, Video(id: "d", title: "D", duration: 60)]
        #expect(DigestFilter().apply(to: all, digests: digests).count == 4)
        #expect(DigestFilter(topic: "Money").apply(to: all, digests: digests).map(\.id) == ["a", "b"])
        #expect(DigestFilter(length: .short).apply(to: all, digests: digests).map(\.id) == ["a", "d"])
        #expect(DigestFilter(topic: "Money", length: .long).apply(to: all, digests: digests).map(\.id) == ["b"])
        #expect(DigestFilter(length: .medium).apply(to: all, digests: digests).isEmpty)
        // "I have 20 minutes": shorter than that, nothing live, nothing of unknown length.
        #expect(DigestFilter(maxMinutes: 20).apply(to: all, digests: digests).map(\.id) == ["a", "d"])
        #expect(DigestFilter(maxMinutes: 60).apply(to: all, digests: digests).map(\.id) == ["a", "b", "d"])
        #expect(!DigestFilter(maxMinutes: 20).isEmpty)
    }

    @Test func videosGroupBySubjectBiggestFirstWithOtherAndUnsummarizedLast() {
        func v(_ id: String) -> Video { Video(id: id, title: id) }
        let digests = ["1": VideoDigest(summary: "s", topic: "Health"), "2": VideoDigest(summary: "s", topic: "Money"),
                       "3": VideoDigest(summary: "s", topic: "Money"), "4": VideoDigest(summary: "s", topic: "Other")]
        let groups = VideoDigester.grouped(["1", "2", "3", "4", "5"].map(v), digests: digests)
        #expect(groups.map(\.topic) == ["Money", "Health", "Other", nil])
        #expect(groups.first?.videos.map(\.id) == ["2", "3"])
        #expect(VideoDigester.topicCounts(in: ["1", "2", "3", "5"].map(v), digests: digests).map(\.topic) == ["Money", "Health"])
    }

    @Test func aQuestionCanBeLimitedToSomeVideos() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        for id in ["one", "two"] {
            TranscriptIndex.save(IndexedTranscript(video: Video(id: id, title: id), added: Date(), passages: [Passage(start: 3, text: "pricing matters here")]), in: directory)
        }
        #expect(Set(TranscriptIndex.excerpts(for: "pricing", in: directory).map(\.video.id)) == ["one", "two"])
        #expect(TranscriptIndex.excerpts(for: "pricing", videoIds: ["two"], in: directory).map(\.video.id) == ["two"])
    }

    @Test func digestsAreKeptAndClearedWithTheirFile() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        #expect(VideoDigestStore.load(in: directory).isEmpty)
        VideoDigestStore.save(["abc": VideoDigest(summary: "S", topic: "History")], in: directory)
        #expect(VideoDigestStore.load(in: directory)["abc"]?.topic == "History")
        VideoDigestStore.clear(in: directory)
        #expect(VideoDigestStore.load(in: directory).isEmpty)
    }

    @Test func passagesOfAVideoAreInOrderAndNilWhenNeverRead() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        TranscriptIndex.save(IndexedTranscript(video: video, added: Date(), passages: [Passage(start: 20, text: "b"), Passage(start: 5, text: "a")]), in: directory)
        TranscriptIndex.save(IndexedTranscript(video: Video(id: "mute", title: "Mute"), added: Date(), passages: []), in: directory)
        #expect(TranscriptIndex.passages(of: "abc", in: directory)?.map(\.text) == ["a", "b"])
        #expect(TranscriptIndex.passages(of: "mute", in: directory)?.isEmpty == true)
        #expect(TranscriptIndex.passages(of: "never", in: directory) == nil)
    }
}

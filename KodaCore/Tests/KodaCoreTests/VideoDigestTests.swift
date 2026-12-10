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
        var exceedsAbove = Int.max

        init(_ draft: DigestDraft, sectionWords: Int = 100_000) { self.draft = draft; self.sectionWords = sectionWords }

        func writes(_ language: Locale.Language) -> String { "English" }
        func summary(_ prompt: String, instructions: String, onPartial: @Sendable (SummaryDraft) -> Void) async throws -> SummaryDraft { SummaryDraft() }
        func part(_ prompt: String, instructions: String) async throws -> SummaryDraft { SummaryDraft() }
        func overview(_ prompt: String, instructions: String, onPartial: @Sendable (String) -> Void) async throws -> String { "" }
        func notes(_ prompt: String, instructions: String) async throws -> [NoteDraft] { [] }
        func answer(_ prompt: String, instructions: String, onPartial: @Sendable (AnswerDraft) -> Void) async throws -> AnswerDraft { AnswerDraft() }
        func digest(_ prompt: String, instructions: String, topics: [String]) async throws -> DigestDraft {
            prompts.withLock { $0.append(prompt) }
            if prompt.split(separator: " ").count > exceedsAbove { throw ReadingError.contextExceeded }
            return draft
        }
    }

    private let video = Video(id: "abc", title: "Europe")
    private func passages(_ count: Int, words: Int = 10) -> [Passage] {
        (0..<count).map { Passage(start: TimeInterval($0 * 10), text: "w\($0) " + String(repeating: "word ", count: words - 1)) }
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

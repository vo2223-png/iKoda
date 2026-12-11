import Foundation
import Synchronization
import Testing
@testable import KodaCore

struct ChapterSummaryTests {
    private typealias Passage = IndexedTranscript.Passage

    /// Answers each overview with the chapter it was asked about, and keeps the prompts.
    private final class Reply: ReadingModel, @unchecked Sendable {
        let sectionWords = 100_000
        let prompts = Mutex<[String]>([])
        let failure: ReadingError?

        init(failure: ReadingError? = nil) { self.failure = failure }

        func writes(_ language: Locale.Language) -> String { "English" }
        func summary(_ prompt: String, instructions: String, onPartial: @Sendable (SummaryDraft) -> Void) async throws -> SummaryDraft { SummaryDraft() }
        func part(_ prompt: String, instructions: String) async throws -> SummaryDraft { SummaryDraft() }
        func notes(_ prompt: String, instructions: String) async throws -> [NoteDraft] { [] }
        func digest(_ prompt: String, instructions: String, topics: [String]) async throws -> DigestDraft { DigestDraft(topic: "", summary: "") }
        func answer(_ prompt: String, instructions: String, onPartial: @Sendable (AnswerDraft) -> Void) async throws -> AnswerDraft { AnswerDraft() }
        func overview(_ prompt: String, instructions: String, onPartial: @Sendable (String) -> Void) async throws -> String {
            prompts.withLock { $0.append(prompt) }
            if let failure { throw failure }
            return "  A line\nabout it.  "
        }
    }

    private let video = Video(id: "abc", title: "Europe")
    private let chapters = [VideoChapter(title: "One", start: 0), VideoChapter(title: "Two", start: 100), VideoChapter(title: "Three", start: 200)]

    /// Thirty varied words a passage, every ten seconds.
    private func passages(upTo end: Int) -> [Passage] {
        stride(from: 0, to: end, by: 10).map { start in
            Passage(start: TimeInterval(start), text: (0..<30).map { "w\(start)_\($0)" }.joined(separator: " "))
        }
    }

    @Test func eachChapterIsReadFromItsOwnPassages() async throws {
        let reader = Reply()
        let result = try await ChapterSummarizer.summarize(chapters, of: video, passages: passages(upTo: 300), reader: reader)
        #expect(result.lines == ["A line about it.", "A line about it.", "A line about it."])
        let prompts = reader.prompts.withLock { $0 }
        #expect(prompts.count == 3)
        #expect(prompts[1].contains("Chapter: Two") && prompts[1].contains("w100_0") && !prompts[1].contains("w90_0") && !prompts[1].contains("w200_0"))
    }

    @Test func aChapterWithNothingSaidKeepsAnEmptyLineAndIsNotAsked() async throws {
        let reader = Reply()
        let sparse = passages(upTo: 100) + [Passage(start: 150, text: "[Music]")] + passages(upTo: 300).filter { $0.start >= 200 }
        let result = try await ChapterSummarizer.summarize(chapters, of: video, passages: sparse, reader: reader)
        #expect(result.lines[1] == "")
        #expect(result.line(1) == nil && result.line(0) != nil)
        #expect(reader.prompts.withLock { $0.count } == 2)
    }

    @Test func aRefusedChapterIsLeftEmptyAndTheRestGoOn() async throws {
        let result = try await ChapterSummarizer.summarize(chapters, of: video, passages: passages(upTo: 300), reader: Reply(failure: .refused))
        #expect(result.lines == ["", "", ""])
    }

    @Test func progressCountsChapters() async throws {
        let seen = Mutex<[Int]>([])
        _ = try await ChapterSummarizer.summarize(chapters, of: video, passages: passages(upTo: 300), reader: Reply()) { done in
            seen.withLock { $0.append(done) }
        }
        #expect(seen.withLock { $0 } == [1, 2, 3])
    }

    @Test func summariesAreOnlyKeptWhileTheChaptersAreTheSame() {
        let kept = ChapterSummaries(starts: [0, 100, 200], lines: ["a", "b", "c"])
        #expect(kept.matches(chapters))
        #expect(!kept.matches(Array(chapters.dropLast())))
        #expect(!kept.matches([VideoChapter(title: "One", start: 0), VideoChapter(title: "Two", start: 120), VideoChapter(title: "Three", start: 200)]))
    }

    @Test func storeRoundTripsAndClears() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        ChapterSummaryStore.save(["abc": ChapterSummaries(starts: [0], lines: ["x"])], in: directory)
        #expect(ChapterSummaryStore.load(in: directory)["abc"]?.lines == ["x"])
        ChapterSummaryStore.clear(in: directory)
        #expect(ChapterSummaryStore.load(in: directory).isEmpty)
    }
}

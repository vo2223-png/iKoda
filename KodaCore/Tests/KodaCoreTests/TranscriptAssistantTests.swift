import Foundation
@testable import KodaCore
import Synchronization
import Testing

/// How a video is read whatever model reads it: the order of the questions, what is skipped,
/// and which citations survive. A scripted model stands in, on the real Stanford transcript.
@Suite("Transcript assistant")
struct TranscriptAssistantTests {
    /// Answers from a script and keeps the prompts it was given.
    final class Script: ReadingModel, @unchecked Sendable {
        let sectionWords: Int
        let prompts = Mutex<[String]>([])
        var refuses: @Sendable (String) -> Bool = { _ in false }
        var limit = Int.max

        init(sectionWords: Int = 100_000) { self.sectionWords = sectionWords }

        func writes(_ language: Locale.Language) -> String { "Esperanto" }

        private func firstPassage(in prompt: String) -> Int {
            let match = prompt.firstMatch(of: /\[(\d+)\]/)
            return match.flatMap { Int($0.1) } ?? 0
        }

        private func check(_ prompt: String) throws {
            prompts.withLock { $0.append(prompt) }
            if prompt.split(separator: " ").count > limit { throw ReadingError.contextExceeded }
            if refuses(prompt) { throw ReadingError.refused }
        }

        func summary(_ prompt: String, instructions: String, onPartial: @Sendable (SummaryDraft) -> Void) async throws -> SummaryDraft {
            try check(prompt)
            return SummaryDraft(text: "Whole.", moments: [MomentDraft(passage: firstPassage(in: prompt), title: "First"), MomentDraft(passage: 99_999, title: "Made up")])
        }

        func part(_ prompt: String, instructions: String) async throws -> SummaryDraft {
            try check(prompt)
            let first = firstPassage(in: prompt)
            // One real moment, one from another part of the video, which this part didn't read.
            return SummaryDraft(text: "Part from \(first).", moments: [MomentDraft(passage: first, title: "Moment \(first)"), MomentDraft(passage: 0, title: "Elsewhere")])
        }

        func overview(_ prompt: String, instructions: String, onPartial: @Sendable (String) -> Void) async throws -> String {
            prompts.withLock { $0.append(prompt) }
            return "Overall."
        }

        func notes(_ prompt: String, instructions: String) async throws -> [NoteDraft] {
            try check(prompt)
            let first = firstPassage(in: prompt)
            return [NoteDraft(passage: first, fact: "Fact \(first)"), NoteDraft(passage: 99_999, fact: "Invented")]
        }

        func digest(_ prompt: String, instructions: String, topics: [String]) async throws -> DigestDraft {
            try check(prompt)
            return DigestDraft(topic: "Other", summary: "Digest.")
        }

        func answer(_ prompt: String, instructions: String, onPartial: @Sendable (AnswerDraft) -> Void) async throws -> AnswerDraft {
            prompts.withLock { $0.append(prompt) }
            return AnswerDraft(text: "Because.", passages: [1, 99_999, 1])
        }
    }

    private func run(_ question: VideoQuestion, _ reader: Script, sectionWords: Int? = nil) async throws -> (VideoAnswer, reads: [(Int, Int)]) {
        let transcript = try TranscriptQuestionsTests.speech()
        var answer = VideoAnswer(), reads: [(Int, Int)] = []
        for try await update in TranscriptAssistant.ask(question, transcript: transcript, language: .init(identifier: "en"),
                                                        reader: reader, sectionWords: sectionWords) {
            switch update {
            case .reading(let done, let total): reads.append((done, total))
            case .answer(let draft): answer = draft
            }
        }
        return (answer, reads)
    }

    @Test func aShortVideoIsReadWholeInTheListenersLanguage() async throws {
        let reader = Script()
        let (answer, reads) = try await run(.summary, reader)
        #expect(reads.isEmpty)
        #expect(answer.text == "Whole.")
        // The model's made-up passage is dropped; the real one stays with its title.
        #expect(answer.moments.map(\.title) == ["First"])
        #expect(reader.prompts.withLock { $0 }.count == 1)
    }

    @Test func aLongVideoIsReadAPartAtATimeThenPutTogether() async throws {
        let reader = Script()
        let transcript = try TranscriptQuestionsTests.speech()
        let words = transcript.paragraphs.reduce(0) { $0 + $1.words.count }
        let (answer, reads) = try await run(.summary, reader, sectionWords: words / 3 + 1)
        let sections = transcript.sections(maxWords: words / 3 + 1).count
        #expect(sections >= 3)
        #expect(reads.first! == (0, sections) && reads.last! == (sections, sections))
        #expect(answer.text == "Overall.")
        // Each part's own moment, none of the ones it cited from outside what it read.
        #expect(answer.moments.count == sections)
        #expect(answer.moments.map(\.paragraph).sorted() == answer.moments.map(\.paragraph))
        // The overview is written from what the parts said.
        let last = try #require(reader.prompts.withLock { $0 }.last)
        #expect(last.contains("Part 1: Part from 0.") && last.contains("Part \(sections):"))
    }

    @Test func aRefusedPartIsSkippedAndAllRefusedIsAnError() async throws {
        let reader = Script()
        reader.refuses = { $0.contains("part 2 of") }
        let transcript = try TranscriptQuestionsTests.speech()
        let words = transcript.paragraphs.reduce(0) { $0 + $1.words.count }
        let (answer, _) = try await run(.summary, reader, sectionWords: words / 3 + 1)
        let sections = transcript.sections(maxWords: words / 3 + 1).count
        #expect(answer.moments.count == sections - 1)

        let all = Script()
        all.refuses = { _ in true }
        await #expect(throws: AIError.refused) { _ = try await run(.summary, all, sectionWords: words / 3 + 1) }
    }

    @Test func aWindowTooSmallIsRetriedWithShorterSections() async throws {
        let reader = Script()
        reader.limit = 300
        let (answer, reads) = try await run(.summary, reader)
        #expect(!reads.isEmpty)
        #expect(answer.text == "Overall.")
        // The first, whole-video try was refused as too big.
        #expect(reader.prompts.withLock { $0 }.first!.split(separator: " ").count > 300)
    }

    @Test func aWindowTooSmallForEvenTheSmallestSectionIsAnError() async throws {
        let reader = Script()
        reader.limit = 1
        await #expect(throws: AIError.tooLarge) { _ = try await run(.summary, reader) }
    }

    @Test func answersCiteRealPassagesOnceAndLongVideosGatherNotesFirst() async throws {
        let reader = Script()
        let (answer, reads) = try await run(.question("Why?"), reader)
        #expect(reads.isEmpty)
        #expect(answer.text == "Because.")
        #expect(answer.moments.map(\.paragraph) == [1])

        let long = Script()
        let transcript = try TranscriptQuestionsTests.speech()
        let words = transcript.paragraphs.reduce(0) { $0 + $1.words.count }
        let (_, longReads) = try await run(.question("Why?"), long, sectionWords: words / 3 + 1)
        #expect(!longReads.isEmpty)
        let final = try #require(long.prompts.withLock { $0 }.last)
        #expect(final.contains("Notes from the whole transcript"))
        #expect(final.contains("Fact 0") && !final.contains("Invented"))
    }
}

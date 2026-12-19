import Foundation
import Synchronization
import Testing
@testable import KodaCore

struct DigestDetailTests {
    private typealias Passage = IndexedTranscript.Passage

    /// Says "Part n" for each part it is shown, "Merged" for neighbours put together, and
    /// keeps every prompt it was given.
    private final class Script: ReadingModel, @unchecked Sendable {
        let sectionWords: Int
        let prompts = Mutex<[String]>([])
        let digestPrompts = Mutex<[String]>([])
        var refuseParts = false
        var fillerParts = false

        init(sectionWords: Int = 100_000) { self.sectionWords = sectionWords }

        func writes(_ language: Locale.Language) -> String { "English" }
        func summary(_ prompt: String, instructions: String, onPartial: @Sendable (SummaryDraft) -> Void) async throws -> SummaryDraft { SummaryDraft() }
        func part(_ prompt: String, instructions: String) async throws -> SummaryDraft { SummaryDraft() }
        func notes(_ prompt: String, instructions: String) async throws -> [NoteDraft] { [] }
        func answer(_ prompt: String, instructions: String, onPartial: @Sendable (AnswerDraft) -> Void) async throws -> AnswerDraft { AnswerDraft() }
        func overview(_ prompt: String, instructions: String, onPartial: @Sendable (String) -> Void) async throws -> String {
            prompts.withLock { $0.append(prompt) }
            guard let match = prompt.firstMatch(of: /This is part (\d+) of/) else { return "Merged" }
            if refuseParts { throw ReadingError.refused }
            return fillerParts ? "-" : "- Part \(match.1)"
        }
        func digest(_ prompt: String, instructions: String, topics: [String]) async throws -> DigestDraft {
            digestPrompts.withLock { $0.append(prompt) }
            return DigestDraft(topic: "History", summary: "Europe in four sentences.")
        }
    }

    private let video = Video(id: "abc", title: "Europe")

    /// `count` passages of `words` words, ten seconds apart.
    private func passages(_ count: Int, words: Int = 40) -> [Passage] {
        (0..<count).map { index in Passage(start: TimeInterval(index * 10), text: (0..<words).map { "w\(index)_\($0)" }.joined(separator: " ") + " n\(index)") }
    }

    @Test func aSummaryKeptBeforePointsExistedStillReads() throws {
        let old = #"{"summary":"S","topic":"Money","made":0}"#
        let digest = try JSONDecoder().decode(VideoDigest.self, from: Data(old.utf8))
        #expect(digest.points.isEmpty)
        let new = VideoDigest(summary: "S", topic: "Money", points: [.init(start: 90, text: "P")])
        let back = try JSONDecoder().decode(VideoDigest.self, from: JSONEncoder().encode(new))
        #expect(back == new)
    }

    @Test func aVideoIsCutIntoAboutAsManyPartsAsPointsWanted() {
        let parts = VideoDigester.pieces(of: passages(100), budget: 100_000, target: 6)
        #expect(parts.count == 6)
        #expect(parts.first?.start == 0)
        #expect(parts.map(\.start) == parts.map(\.start).sorted())
        #expect(parts.map { $0.text.split(separator: " ").count }.reduce(0, +) == 4100)
    }

    @Test func aShortVideoIsOnePartAndAWindowThatIsSmallMakesMore() {
        #expect(VideoDigester.pieces(of: passages(5), budget: 100_000, target: 6).count == 1)
        let small = VideoDigester.pieces(of: passages(100), budget: 500, target: 6)
        #expect(small.count >= 9)
        #expect(small.allSatisfy { $0.text.split(separator: " ").count <= 600 })
    }

    @Test func neighboursAreGroupedEvenly() {
        let items = (0..<10).map { VideoDigester.Piece(start: TimeInterval($0), text: "\($0)") }
        let groups = VideoDigester.grouped(items, into: 4)
        #expect(groups.count == 4)
        #expect(groups.flatMap { $0 } == items)
        #expect(groups.map(\.count).max()! - groups.map(\.count).min()! <= 1)
        #expect(VideoDigester.grouped(Array(items.prefix(3)), into: 4).count == 3)
    }

    @Test func aBriefSummaryIsOneCallWithNoPoints() async throws {
        let reader = Script()
        let digest = try #require(await VideoDigester.digest(of: video, passages: passages(100), reader: reader, detail: .brief))
        #expect(digest.points.isEmpty)
        #expect(reader.prompts.withLock { $0 }.isEmpty)
        #expect(reader.digestPrompts.withLock { $0 }.count == 1)
    }

    @Test func aStandardSummaryReadsEveryPartAndKeepsThemAsPoints() async throws {
        let reader = Script()
        let digest = try #require(await VideoDigester.digest(of: video, passages: passages(100), reader: reader, detail: .standard))
        #expect(digest.points.count == 6)
        #expect(digest.points.map(\.text) == (1...6).map { "Part \($0)" })
        #expect(digest.points.first?.start == 0)
        #expect(digest.summary == "Europe in four sentences.")
        // The summary is written from the parts' own words, with the time each starts.
        let prompt = try #require(reader.digestPrompts.withLock { $0 }.first)
        #expect(prompt.contains("(0:00) Part 1"))
        #expect(prompt.contains("Part 6"))
        #expect(!prompt.contains("w5_5"))
    }

    @Test func aLongVideoOnASmallWindowIsReadWholeThenBroughtDownToThePointsWanted() async throws {
        let reader = Script(sectionWords: 400)
        let digest = try #require(await VideoDigester.digest(of: video, passages: passages(100), reader: reader, detail: .standard))
        #expect(digest.points.count == 6)
        let prompts = reader.prompts.withLock { $0 }
        let parts = prompts.filter { $0.contains("This is part") }
        #expect(parts.count >= 10)
        #expect(prompts.count > parts.count)
        #expect(digest.points.map(\.start) == digest.points.map(\.start).sorted())
    }

    @Test func sponsorMessagesAreNotRead() async throws {
        let reader = Script()
        var all = passages(100)
        all[40] = Passage(start: 400, text: "BRAND-SPONSOR use code SAVE")
        _ = try await VideoDigester.digest(of: video, passages: all, reader: reader, detail: .standard, skipping: [395...405])
        #expect(!reader.prompts.withLock { $0 }.contains { $0.contains("BRAND-SPONSOR") })
    }

    @Test func partsThatAreOnlyFillerAreLeftOutAndAVideoOfNothingElseHasNoSummary() async throws {
        let reader = Script()
        reader.fillerParts = true
        #expect(try await VideoDigester.digest(of: video, passages: passages(100), reader: reader, detail: .standard) == nil)
    }

    @Test func partsTheModelRefusesLeaveNothingToSumUp() async {
        let reader = Script()
        reader.refuseParts = true
        await #expect(throws: AIError.refused) {
            try await VideoDigester.digest(of: video, passages: passages(100), reader: reader, detail: .detailed)
        }
    }

    @Test func aRepliesBulletIsDropped() {
        #expect(VideoDigester.line("- Rome fell.\n  Slowly. ") == "Rome fell. Slowly.")
        #expect(VideoDigester.line("-") == "-")
        #expect(VideoDigester.line("• Plain") == "Plain")
    }
}

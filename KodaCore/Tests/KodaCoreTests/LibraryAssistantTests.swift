import Foundation
@testable import KodaCore
import Testing

@Suite("Library assistant")
struct LibraryAssistantTests {
    private func excerpts(_ count: Int) -> [TranscriptIndex.Excerpt] {
        (0..<count).map { .init(video: Video(id: "v\($0)", title: "Video \($0)"), start: Double($0) * 60, text: "words about pricing \($0)") }
    }

    @Test func citationsBecomeMomentsAndInventedOnesAreDropped() async throws {
        let reader = TranscriptAssistantTests.Script()
        // The script cites passage 1, a number that was never given, and 1 again.
        let answer = try await LibraryAssistant.ask("Why?", excerpts: excerpts(3), reader: reader) { _ in }
        #expect(answer.text == "Because.")
        #expect(answer.moments.map(\.video.id) == ["v1"])
        #expect(answer.moments.first?.start == 60)
    }

    @Test func thePromptNumbersTheExcerptsWithTheirVideo() async throws {
        let reader = TranscriptAssistantTests.Script()
        _ = try await LibraryAssistant.ask("Why?", excerpts: excerpts(2), reader: reader) { _ in }
        let prompt = reader.prompts.withLock { $0 }.last ?? ""
        #expect(prompt.contains("Question: Why?"))
        #expect(prompt.contains("[1] \"Video 1\" (1:00) words about pricing 1"))
    }

    @Test func onlyAsManyExcerptsAsFitAreSent() {
        let used = LibraryAssistant.fitting(excerpts(50), words: 60)
        #expect(used.count > 0 && used.count < 50)
        #expect(used.map(\.video.id) == (0..<used.count).map { "v\($0)" })
    }

    @Test func aWindowTooSmallForOneExcerptStillSendsIt() {
        #expect(LibraryAssistant.fitting(excerpts(5), words: 1).count == 1)
    }
}

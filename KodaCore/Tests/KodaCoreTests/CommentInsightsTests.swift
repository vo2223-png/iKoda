import Foundation
@testable import KodaCore
import Testing

@Suite("Comment insights")
struct CommentInsightsTests {
    private func comment(_ text: String, likes: String = "") -> VideoComment {
        VideoComment(id: UUID().uuidString, author: "Someone", authorChannelId: nil, avatar: nil, text: text,
                     published: "1 day ago", likes: likes, replies: "", isCreator: false, isVerified: false)
    }

    @Test func promptKeepsOrderLikesAndFlattensLines() throws {
        let prompt = try #require(CommentInsights.prompt([comment("First\nline", likes: "2K"), comment("Second")], words: 1000))
        #expect(prompt.contains("- [2K likes] First line"))
        #expect(prompt.range(of: "First")!.lowerBound < prompt.range(of: "Second")!.lowerBound)
    }

    @Test func promptStopsWhereTheRoomEndsAndCutsLongComments() throws {
        let long = String(repeating: "word ", count: 200)
        let prompt = try #require(CommentInsights.prompt([comment(long), comment("after")], words: 20))
        #expect(prompt.contains("…"))
        #expect(!prompt.contains("after"))
    }

    @Test func nothingToReadGivesNothing() {
        #expect(CommentInsights.prompt([], words: 100) == nil)
        #expect(CommentInsights.prompt([comment("  \n ")], words: 100) == nil)
    }

    @Test func readAsksTheModelOnceInTheListenersLanguage() async throws {
        let script = TranscriptAssistantTests.Script()
        let text = try await CommentInsights.read([comment("Great song")], language: .init(identifier: "en"), reader: script) { _ in }
        #expect(text == "Overall.")
        #expect(script.prompts.withLock { $0.count } == 1)
        #expect(try await CommentInsights.read([], language: .init(identifier: "en"), reader: script) { _ in } == nil)
    }

    @Test func sectionsSplitOnHeadingsAndBullets() {
        let text = "## Recurring Ideas\n• Praise for the voice.\n- Many miss him.\n\n## Open Questions\n* What next?"
        #expect(CommentInsights.sections(text) == [
            .init(title: "Recurring Ideas", points: ["Praise for the voice.", "Many miss him."]),
            .init(title: "Open Questions", points: ["What next?"]),
        ])
    }

    @Test func aReplyWithoutHeadingsIsOneUntitledSection() {
        #expect(CommentInsights.sections("• Calm mood\n• Some questions") == [
            .init(title: "", points: ["Calm mood", "Some questions"]),
        ])
    }
}

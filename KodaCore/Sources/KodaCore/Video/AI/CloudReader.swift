import Foundation

/// A cloud provider's model as a `ReadingModel`: each prompt is one request, answered as a JSON
/// object of the shape named in the instructions. The reply isn't streamed, so an answer arrives
/// whole.
public struct CloudReader: ReadingModel {
    public let provider: AIProvider
    let model: String
    let key: String
    let cloud: AICloud

    public init(provider: AIProvider, model: String, key: String, cloud: AICloud = AICloud()) {
        self.provider = provider
        self.model = model
        self.key = key
        self.cloud = cloud
    }

    public var sectionWords: Int { provider.sectionWords }

    public func writes(_ language: Locale.Language) -> String {
        Locale(identifier: "en").localizedString(forLanguageCode: language.languageCode?.identifier ?? "en") ?? "English"
    }

    // MARK: Replies

    private struct SummaryReply: Decodable {
        var overview: String?
        var summary: String?
        var moments: [MomentReply]?
    }

    private struct MomentReply: Decodable {
        var passage: Passage
        var title: String?
    }

    private struct NotesReply: Decodable {
        var notes: [NoteReply]?
    }

    private struct NoteReply: Decodable {
        var passage: Passage
        var fact: String?
    }

    private struct AnswerReply: Decodable {
        var answer: String?
        var passages: [Passage]?
    }

    /// A passage number, which models sometimes write as text ("12", "[12]").
    private struct Passage: Decodable {
        var number: Int

        init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let value = try? container.decode(Int.self) {
                number = value
            } else {
                let text = try container.decode(String.self)
                guard let value = Int(text.filter(\.isNumber)) else {
                    throw DecodingError.dataCorruptedError(in: container, debugDescription: "No passage number in \(text)")
                }
                number = value
            }
        }
    }

    // MARK: ReadingModel

    public func summary(_ prompt: String, instructions: String, onPartial: @Sendable (SummaryDraft) -> Void) async throws -> SummaryDraft {
        let reply: SummaryReply = try await json(prompt, instructions: instructions + """
             Reply with only a JSON object: {"overview": "what the video is about and what it concludes, in two to four plain \
            sentences", "moments": [{"passage": 12, "title": "what happens there, in under ten words"}]} with three to six \
            moments in the order they happen, "passage" being the number in brackets.
            """)
        return SummaryDraft(text: reply.overview ?? reply.summary ?? "", moments: moments(reply))
    }

    public func part(_ prompt: String, instructions: String) async throws -> SummaryDraft {
        let reply: SummaryReply = try await json(prompt, instructions: instructions + """
             Reply with only a JSON object: {"summary": "what this part says, in one or two plain sentences", \
            "moments": [{"passage": 12, "title": "what happens there, in under ten words"}]} with one to three moments in order, \
            "passage" being the number in brackets.
            """)
        return SummaryDraft(text: reply.summary ?? reply.overview ?? "", moments: moments(reply))
    }

    public func overview(_ prompt: String, instructions: String, onPartial: @Sendable (String) -> Void) async throws -> String {
        try await text(prompt, instructions: instructions, json: false).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func notes(_ prompt: String, instructions: String) async throws -> [NoteDraft] {
        let reply: NotesReply = try await json(prompt, instructions: instructions + """
             Reply with only a JSON object: {"notes": [{"passage": 12, "fact": "what it says, in one short sentence"}]} with up \
            to five notes about what helps answer the question, or an empty list if nothing does.
            """)
        return (reply.notes ?? []).compactMap { note in note.fact.map { NoteDraft(passage: note.passage.number, fact: $0) } }
    }

    public func answer(_ prompt: String, instructions: String, onPartial: @Sendable (AnswerDraft) -> Void) async throws -> AnswerDraft {
        let reply: AnswerReply = try await json(prompt, instructions: instructions + """
             Reply with only a JSON object: {"answer": "the answer, short and direct, in the language of the question; if the \
            transcript doesn't answer it, say the video doesn't say", "passages": [12, 15]} with up to five numbers in brackets of the \
            passages the answer comes from, most important first, and none if the video doesn't say.
            """)
        return AnswerDraft(text: reply.answer ?? "", passages: (reply.passages ?? []).map(\.number))
    }

    // MARK: Requests

    private func moments(_ reply: SummaryReply) -> [MomentDraft] {
        (reply.moments ?? []).map { MomentDraft(passage: $0.passage.number, title: $0.title ?? "") }
    }

    private func text(_ prompt: String, instructions: String, json: Bool) async throws -> String {
        do {
            return try await cloud.complete(provider, model: model, key: key, instructions: instructions, prompt: prompt, json: json)
        } catch AIError.tooLarge {
            throw ReadingError.contextExceeded
        }
    }

    private func json<Reply: Decodable>(_ prompt: String, instructions: String) async throws -> Reply {
        let text = try await text(prompt, instructions: instructions, json: true)
        // Models sometimes wrap the object in a code fence or a sentence.
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end,
              let reply = try? JSONDecoder().decode(Reply.self, from: Data(text[start...end].utf8)) else {
            throw AIError.badReply(provider)
        }
        return reply
    }
}

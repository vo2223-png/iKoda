import Foundation

/// A moment a model points to: the passage's number and what happens there.
public struct MomentDraft: Sendable, Hashable {
    public var passage: Int
    public var title: String

    public init(passage: Int, title: String) {
        self.passage = passage
        self.title = title
    }
}

/// A summary of a video, or of one part of it.
public struct SummaryDraft: Sendable, Hashable {
    public var text: String
    public var moments: [MomentDraft]

    public init(text: String = "", moments: [MomentDraft] = []) {
        self.text = text
        self.moments = moments
    }
}

public struct NoteDraft: Sendable, Hashable {
    public var passage: Int
    public var fact: String

    public init(passage: Int, fact: String) {
        self.passage = passage
        self.fact = fact
    }
}

/// What a video is about, in a couple of sentences, and the subject it is filed under.
public struct DigestDraft: Sendable, Hashable {
    public var topic: String
    public var summary: String

    public init(topic: String, summary: String) {
        self.topic = topic
        self.summary = summary
    }
}

public struct AnswerDraft: Sendable, Hashable {
    public var text: String
    public var passages: [Int]

    public init(text: String = "", passages: [Int] = []) {
        self.text = text
        self.passages = passages
    }
}

public enum ReadingError: Error, Sendable, Equatable {
    /// The model's safety filters declined this part; the rest can still be read.
    case refused
    /// More than the model takes at once; the reader tries again with shorter sections.
    case contextExceeded
}

/// Whatever reads a transcript for Ask and Summarize. `TranscriptAssistant` decides what to read
/// and how to put the findings together; a reading model only answers one prompt at a time, so a
/// provider is added by writing one of these. Streaming models call `onPartial` with what they
/// have so far (only what is safe to show: a moment whose title has begun, a citation whose
/// number is complete); the others skip it. Each call returns the whole result.
public protocol ReadingModel: Sendable {
    /// Words of transcript to put in one prompt.
    var sectionWords: Int { get }

    /// The name of `language` as the model should be told to write in it, falling back to what
    /// it can write.
    func writes(_ language: Locale.Language) -> String

    /// A whole video's overview and three to six key moments.
    func summary(_ prompt: String, instructions: String, onPartial: @Sendable (SummaryDraft) -> Void) async throws -> SummaryDraft
    /// One part of a longer video: what it says and up to three moments.
    func part(_ prompt: String, instructions: String) async throws -> SummaryDraft
    /// One overview, from what each part of a longer video says.
    func overview(_ prompt: String, instructions: String, onPartial: @Sendable (String) -> Void) async throws -> String
    /// What a section says that helps answer a question.
    func notes(_ prompt: String, instructions: String) async throws -> [NoteDraft]
    /// What a video says in a couple of sentences, and which of `topics` it belongs to.
    func digest(_ prompt: String, instructions: String, topics: [String]) async throws -> DigestDraft
    /// The answer, and the passages it comes from.
    func answer(_ prompt: String, instructions: String, onPartial: @Sendable (AnswerDraft) -> Void) async throws -> AnswerDraft
}

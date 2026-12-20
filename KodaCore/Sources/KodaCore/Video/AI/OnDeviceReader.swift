#if !os(tvOS)
import Foundation
import FoundationModels

public enum OnDeviceAvailability: Sendable, Equatable {
    case available
    /// The device can, but Apple Intelligence is off.
    case notEnabled
    /// The model is still downloading or otherwise not ready yet.
    case notReady
    /// This device can't run it.
    case unsupported
}

/// Apple Intelligence's on-device model: nothing leaves the device. Guided generation returns
/// passage numbers as numbers, so a citation is never a guess at a pattern in the text.
public struct OnDeviceReader: ReadingModel {
    public init() {}

    public static var availability: OnDeviceAvailability {
        switch SystemLanguageModel.default.availability {
        case .available: .available
        case .unavailable(.appleIntelligenceNotEnabled): .notEnabled
        case .unavailable(.modelNotReady): .notReady
        case .unavailable: .unsupported
        }
    }

    /// A quarter of the model's window in words leaves room for the instructions, the schema and
    /// the answer.
    public var sectionWords: Int { max(300, SystemLanguageModel.default.contextSize / 4) }

    /// The listener's language if the model writes it, else English.
    public func writes(_ language: Locale.Language) -> String {
        let code = language.languageCode?.identifier ?? "en"
        let supported = SystemLanguageModel.default.supportsLocale(Locale(identifier: code))
        return Locale(identifier: "en").localizedString(forLanguageCode: supported ? code : "en") ?? "English"
    }

    /// Summing up and answering from a transcript transforms what someone said, the use Apple's
    /// permissive guardrails are for: under the default ones, a part of Jobs' Stanford speech
    /// (which talks of illness and death) was refused.
    private func session(_ instructions: String) -> LanguageModelSession {
        LanguageModelSession(model: SystemLanguageModel(guardrails: .permissiveContentTransformations), instructions: instructions)
    }

    private func translated<Result>(_ work: () async throws -> Result) async throws -> Result {
        do {
            return try await work()
        } catch let error as LanguageModelSession.GenerationError {
            switch error {
            case .guardrailViolation, .refusal: throw ReadingError.refused
            case .exceededContextWindowSize: throw ReadingError.contextExceeded
            case .unsupportedLanguageOrLocale: throw OnDeviceError.language
            case .assetsUnavailable: throw OnDeviceError.notReady
            default: throw OnDeviceError.failed
            }
        } catch {
            // From OS 27 the model throws `LanguageModelError` and `GenerationError` is deprecated.
            if #available(iOS 27.0, macOS 27.0, *), let error = error as? LanguageModelError {
                switch error {
                case .guardrailViolation, .refusal: throw ReadingError.refused
                case .contextSizeExceeded: throw ReadingError.contextExceeded
                case .unsupportedLanguageOrLocale: throw OnDeviceError.language
                default: throw OnDeviceError.failed
                }
            }
            throw error
        }
    }

    // MARK: Summary

    @Generable struct Summary {
        @Guide(description: "What the video is about and what it concludes, in two to four plain sentences")
        var overview: String
        @Guide(description: "The video's key moments, in the order they happen", .count(3...6))
        var moments: [Moment]
    }

    @Generable struct Part {
        @Guide(description: "What this part of the video says, in one or two plain sentences")
        var summary: String
        @Guide(description: "This part's key moments, in order", .count(1...3))
        var moments: [Moment]
    }

    @Generable struct Moment {
        @Guide(description: "The number in brackets of the passage where it happens")
        var passage: Int
        @Guide(description: "What happens there, in under ten words")
        var title: String
    }

    public func summary(_ prompt: String, instructions: String, onPartial: @Sendable (SummaryDraft) -> Void) async throws -> SummaryDraft {
        try await translated {
            var last = SummaryDraft()
            for try await snapshot in session(instructions).streamResponse(to: prompt, generating: Summary.self) {
                let partial = snapshot.content
                // A moment counts once its title has begun: until then its number may still be
                // being written ("1" of "12").
                let moments = (partial.moments ?? []).compactMap { moment in
                    moment.title.flatMap { title in moment.passage.map { MomentDraft(passage: $0, title: title) } }
                }
                last = SummaryDraft(text: partial.overview ?? "", moments: moments)
                onPartial(last)
            }
            return last
        }
    }

    public func part(_ prompt: String, instructions: String) async throws -> SummaryDraft {
        try await translated {
            let part = try await session(instructions).respond(to: prompt, generating: Part.self).content
            return SummaryDraft(text: part.summary, moments: part.moments.map { MomentDraft(passage: $0.passage, title: $0.title) })
        }
    }

    public func overview(_ prompt: String, instructions: String, onPartial: @Sendable (String) -> Void) async throws -> String {
        try await translated {
            var last = ""
            for try await snapshot in session(instructions).streamResponse(to: prompt) {
                last = snapshot.content
                onPartial(last)
            }
            return last
        }
    }

    // MARK: Digest

    @Generable struct Digest {
        @Guide(description: "The subject the video belongs to", .anyOf(VideoDigester.topics))
        var topic: String
        @Guide(description: "What the video says, in as many plain sentences as the instructions ask, starting with its subject")
        var summary: String
    }

    public func digest(_ prompt: String, instructions: String, topics: [String]) async throws -> DigestDraft {
        try await translated {
            let digest = try await session(instructions).respond(to: prompt, generating: Digest.self).content
            return DigestDraft(topic: digest.topic, summary: digest.summary)
        }
    }

    // MARK: Questions

    @Generable struct Answer {
        @Guide(description: "The answer, short and direct, in the language of the question. If the transcript doesn't answer it, say the video doesn't say.")
        var answer: String
        @Guide(description: "The numbers in brackets of the passages the answer comes from, most important first; none if the video doesn't say", .maximumCount(5))
        var passages: [Int]
    }

    @Generable struct Notes {
        @Guide(description: "What these passages say that helps answer the question; none if nothing", .maximumCount(5))
        var notes: [Note]
    }

    @Generable struct Note {
        @Guide(description: "The number in brackets of the passage it comes from")
        var passage: Int
        @Guide(description: "What it says, in one short sentence")
        var fact: String
    }

    public func notes(_ prompt: String, instructions: String) async throws -> [NoteDraft] {
        try await translated {
            try await session(instructions).respond(to: prompt, generating: Notes.self).content.notes
                .map { NoteDraft(passage: $0.passage, fact: $0.fact) }
        }
    }

    public func answer(_ prompt: String, instructions: String, onPartial: @Sendable (AnswerDraft) -> Void) async throws -> AnswerDraft {
        try await translated {
            var last: Answer.PartiallyGenerated?
            for try await snapshot in session(instructions).streamResponse(to: prompt, generating: Answer.self) {
                last = snapshot.content
                // The last number may still be being written until the answer is complete.
                onPartial(AnswerDraft(text: snapshot.content.answer ?? "", passages: Array((snapshot.content.passages ?? []).dropLast())))
            }
            return AnswerDraft(text: last?.answer ?? "", passages: last?.passages ?? [])
        }
    }
}

enum OnDeviceError: LocalizedError {
    case language, notReady, failed

    var errorDescription: String? {
        switch self {
        case .language: "Apple Intelligence doesn't read this video's language yet."
        case .notReady: "Apple Intelligence isn't ready yet. Try again in a moment."
        case .failed: "Something went wrong. Try again."
        }
    }
}
#endif

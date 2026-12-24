import Foundation
import NaturalLanguage

extension Transcript {
    /// The passages with their translated text. A translation has no word times of its own (it
    /// reorders words), so on a track that has them the words are spread over the time the passage
    /// was spoken, by length: the fill sweeps through at the speaker's pace, close to where they are
    /// but never exact.
    public func translated(with texts: [Int: String]) -> Transcript? {
        var transcript = self
        guard !texts.isEmpty else { return nil }
        let timed = transcript.isWordTimed
        transcript.paragraphs = transcript.paragraphs.map { paragraph in
            guard let text = texts[paragraph.id] else { return paragraph }
            let pieces = Self.pieces(of: text)
            guard !pieces.isEmpty else { return paragraph }
            let begin = timed ? (paragraph.words.first?.start ?? paragraph.start) : paragraph.start
            let span = timed ? max(paragraph.end - begin, 0) : 0
            let weights = pieces.map { Double($0.count + 1) }
            let total = weights.reduce(0, +)
            var passed = 0.0
            let words = zip(pieces, weights).map { piece, weight in
                defer { passed += weight }
                return TranscriptWord(text: piece, start: begin + span * passed / total)
            }
            return TranscriptParagraph(id: paragraph.id, start: paragraph.start, end: paragraph.end, words: words)
        }
        return transcript
    }

    /// Text cut into the pieces that light one at a time: its words, and where a word is too long
    /// to be one (Japanese and Chinese have no spaces) the pieces the system's tokenizer finds, each
    /// keeping the punctuation after it.
    private static func pieces(of text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace).flatMap { word -> [String] in
            guard word.count > 12 else { return [String(word)] }
            // The tokenizer's positions belong to its own string, not to the substring's source.
            let string = String(word)
            let tokenizer = NLTokenizer(unit: .word)
            tokenizer.string = string
            var starts = tokenizer.tokens(for: string.startIndex..<string.endIndex).map(\.lowerBound)
            guard starts.count > 1 else { return [string] }
            // Leading punctuation belongs to the first piece.
            starts[0] = string.startIndex
            let ends = starts.dropFirst() + [string.endIndex]
            return zip(starts, ends).map { String(string[$0..<$1]) }
        }
    }

    /// The passages cut into batches a model translates in one reply, from the one being spoken on and
    /// then those before it, so what is about to be read comes first.
    public func translationBatches(from current: Int = 0, words limit: Int = 500) -> [[TranscriptParagraph]] {
        let split = min(max(0, current), paragraphs.count)
        return [Array(paragraphs[split...]), Array(paragraphs[..<split])].flatMap { run in
            var batches: [[TranscriptParagraph]] = []
            var size = 0
            for paragraph in run where !paragraph.words.isEmpty {
                if batches.isEmpty || size + paragraph.words.count > limit {
                    batches.append([])
                    size = 0
                }
                batches[batches.count - 1].append(paragraph)
                size += paragraph.words.count
            }
            return batches
        }
    }
}

extension CloudReader {
    /// These passages in another language, by passage id. For devices without Apple's Translation.
    public func translate(_ paragraphs: [TranscriptParagraph], into language: Locale.Language) async throws -> [Int: String] {
        let prompt = paragraphs.map { "[\($0.id)] \($0.text)" }.joined(separator: "\n")
        return try await translations(prompt, language: writes(language), wanted: Set(paragraphs.map(\.id)))
    }
}

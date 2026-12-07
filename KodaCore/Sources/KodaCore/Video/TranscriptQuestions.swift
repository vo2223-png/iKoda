import Foundation

// MARK: - Sections

extension Transcript {
    /// The passages in runs of at most `maxWords` words, in order, so a long video can be read
    /// a part at a time by a model whose context holds only so much. A passage is never split;
    /// one longer than the limit is a run of its own.
    public func sections(maxWords: Int) -> [[TranscriptParagraph]] {
        var sections: [[TranscriptParagraph]] = []
        var current: [TranscriptParagraph] = []
        var count = 0
        for paragraph in paragraphs {
            if !current.isEmpty, count + paragraph.words.count > maxWords {
                sections.append(current)
                current = []
                count = 0
            }
            current.append(paragraph)
            count += paragraph.words.count
        }
        if !current.isEmpty { sections.append(current) }
        return sections
    }
}

extension TranscriptParagraph {
    /// The passage as a model reads it: its number, which an answer cites, and where it starts.
    var excerpt: String { "[\(id)] (\(Self.clock(start))) \(text)" }

    static func clock(_ seconds: TimeInterval) -> String {
        let time = max(0, Int(seconds))
        return time >= 3600
            ? String(format: "%d:%02d:%02d", time / 3600, time / 60 % 60, time % 60)
            : String(format: "%d:%02d", time / 60, time % 60)
    }
}

// MARK: - Answers

/// A moment of the video an answer rests on: the passage, where it starts, and in a summary what
/// happens there.
public struct VideoMoment: Sendable, Hashable, Identifiable {
    public var paragraph: Int
    public var start: TimeInterval
    public var title: String
    public var id: Int { paragraph }

    public init(paragraph: Int, start: TimeInterval, title: String) {
        self.paragraph = paragraph
        self.start = start
        self.title = title
    }
}

public struct VideoAnswer: Sendable, Hashable {
    public var text: String
    public var moments: [VideoMoment]

    public init(text: String = "", moments: [VideoMoment] = []) {
        self.text = text
        self.moments = moments
    }
}

public enum VideoQuestion: Sendable, Hashable {
    /// What the video says and its key moments, as a summarizer gives them.
    case summary
    case question(String)
}

extension Transcript {
    /// Moments for the passage numbers a model gave, keeping only real passages (from `within`,
    /// when it read only those), each once, in the order given.
    func moments(_ cited: [(paragraph: Int, title: String)], within: [TranscriptParagraph]? = nil) -> [VideoMoment] {
        let allowed = Set((within ?? paragraphs).map(\.id))
        var seen = Set<Int>()
        return cited.compactMap { cite in
            guard allowed.contains(cite.paragraph), paragraphs.indices.contains(cite.paragraph),
                  seen.insert(cite.paragraph).inserted else { return nil }
            return VideoMoment(paragraph: cite.paragraph, start: paragraphs[cite.paragraph].start,
                               title: cite.title.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }
}

import Foundation

/// A video's notes as Markdown: what it says, its chapters and the moments saved from it, each
/// time a link that opens the video there. Built only from what is already kept, so it needs no
/// transcript and no AI.
public enum VideoNotes {
    /// Whether there is anything to export beyond the title: a summary, chapter lines or saved moments.
    public static func hasNotes(digest: VideoDigest?, chapterLines: ChapterSummaries?, moments: [SavedMoment]) -> Bool {
        !(digest?.summary.isEmpty ?? true) || chapterLines != nil || !moments.isEmpty
    }

    /// One video: its title, channel, summary, chapters (with their lines) and saved moments.
    public static func markdown(_ video: Video, digest: VideoDigest?, chapters: [VideoChapter] = [],
                                chapterLines: ChapterSummaries? = nil, moments: [SavedMoment] = []) -> String {
        var lines = ["# \(title(video))"]
        lines += body(video, digest: digest, chapters: chapters, chapterLines: chapterLines, moments: moments, level: 2)
        return lines.joined(separator: "\n") + "\n"
    }

    /// Everything kept about a group of videos on one subject: a heading, then each video with its
    /// summary and moments.
    public static func markdown(topic: String, entries: [(video: Video, digest: VideoDigest?, moments: [SavedMoment])]) -> String {
        var lines = ["# \(topic)"]
        for entry in entries {
            lines.append("")
            lines.append("## [\(title(entry.video))](\(link(entry.video)))")
            lines += body(entry.video, digest: entry.digest, chapters: [], chapterLines: nil, moments: entry.moments, level: 3,
                          heading: false)
        }
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: Parts

    private static func body(_ video: Video, digest: VideoDigest?, chapters: [VideoChapter], chapterLines: ChapterSummaries?,
                             moments: [SavedMoment], level: Int, heading: Bool = true) -> [String] {
        var lines: [String] = []
        var credit = [String]()
        if let channel = video.channel?.name { credit.append("*\(channel)*") }
        if heading { credit.append("[Watch on YouTube](\(link(video)))") }
        if !credit.isEmpty { lines += ["", credit.joined(separator: " · ")] }
        if let digest, !digest.summary.isEmpty {
            lines += ["", digest.summary]
            if !digest.topic.isEmpty, digest.topic != "Other" { lines += ["", "Topic: \(digest.topic)"] }
            if !digest.points.isEmpty {
                lines += ["", "\(String(repeating: "#", count: level)) Key Points", ""]
                for point in digest.points {
                    lines.append("- [\(clock(point.start))](\(link(video, at: point.start))) \(point.text)")
                }
            }
        }
        if !chapters.isEmpty {
            let marks = String(repeating: "#", count: level)
            lines += ["", "\(marks) Chapters", ""]
            let matching = chapterLines.flatMap { $0.matches(chapters) ? $0 : nil }
            for (index, chapter) in chapters.enumerated() {
                var line = "- [\(clock(chapter.start))](\(link(video, at: chapter.start))) \(chapter.title)"
                if let said = matching?.line(index) { line += " — \(said)" }
                lines.append(line)
            }
        }
        if !moments.isEmpty {
            let marks = String(repeating: "#", count: level)
            lines += ["", "\(marks) Saved Moments", ""]
            for moment in moments.sorted(by: { $0.start < $1.start }) {
                lines.append("- [\(clock(moment.start))](\(link(video, at: moment.start))) \(moment.quote)")
                if !moment.note.isEmpty { lines.append("  - Note: \(moment.note)") }
            }
        }
        return lines
    }

    private static func title(_ video: Video) -> String {
        let trimmed = video.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Untitled Video" : trimmed
    }

    static func link(_ video: Video, at start: TimeInterval? = nil) -> String {
        "https://youtu.be/\(video.id)" + (start.map { "?t=\(Int($0))" } ?? "")
    }

    /// 2:34, or 1:02:34 from an hour.
    static func clock(_ seconds: TimeInterval) -> String {
        let total = Int(seconds)
        return total >= 3600
            ? String(format: "%d:%02d:%02d", total / 3600, total % 3600 / 60, total % 60)
            : String(format: "%d:%02d", total / 60, total % 60)
    }
}

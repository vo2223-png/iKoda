import Foundation

/// A passage of a video the listener kept: where it is, what is said there, and a note of their own.
/// It holds the `Video`, so it plays and lists without the transcript index, which can be cleared.
public struct SavedMoment: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var video: Video
    public var start: TimeInterval
    public var quote: String
    public var note: String
    public var saved: Date

    public init(id: UUID = UUID(), video: Video, start: TimeInterval, quote: String, note: String = "", saved: Date = Date()) {
        self.id = id
        self.video = video
        self.start = start
        self.quote = quote
        self.note = note
        self.saved = saved
    }

    /// Two saves within a few seconds of one video are the same moment.
    static func same(_ a: SavedMoment, _ video: String, _ start: TimeInterval) -> Bool {
        a.video.id == video && abs(a.start - start) < 3
    }

    /// The moments as Markdown, grouped by video in the order the videos were first saved, each
    /// moment a link that opens the video at that second.
    public static func markdown(_ moments: [SavedMoment]) -> String {
        var order: [String] = []
        var groups: [String: [SavedMoment]] = [:]
        for moment in moments.sorted(by: { $0.saved < $1.saved }) {
            if groups[moment.video.id] == nil { order.append(moment.video.id) }
            groups[moment.video.id, default: []].append(moment)
        }
        var lines = ["# Saved Moments"]
        for id in order {
            guard let group = groups[id], let video = group.first?.video else { continue }
            lines.append("")
            let title = video.title.isEmpty ? "Untitled Video" : video.title
            lines.append("## [\(title)](https://youtu.be/\(video.id))")
            if let channel = video.channel?.name { lines.append("*\(channel)*") }
            for moment in group.sorted(by: { $0.start < $1.start }) {
                lines.append("")
                let seconds = Int(moment.start)
                let time = seconds >= 3600
                    ? String(format: "%d:%02d:%02d", seconds / 3600, seconds % 3600 / 60, seconds % 60)
                    : String(format: "%d:%02d", seconds / 60, seconds % 60)
                lines.append("- [\(time)](https://youtu.be/\(video.id)?t=\(seconds)) \(moment.quote)")
                if !moment.note.isEmpty { lines.append("  - Note: \(moment.note)") }
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

import Foundation

/// A folder of Markdown notes for the library: one file per video, in a folder for its topic.
public enum NotesFolder {
    public struct Entry: Sendable {
        public var video: Video
        public var topic: String?
        public var markdown: String

        public init(video: Video, topic: String?, markdown: String) {
            self.video = video
            self.topic = topic
            self.markdown = markdown
        }
    }

    public struct File: Equatable, Sendable {
        /// Relative to the folder: "Business/Why money loses value.md".
        public var path: String
        public var text: String
    }

    /// What a name can't hold in a file name on any of the platforms, taken out.
    public static func safeName(_ text: String, fallback: String) -> String {
        let blocked = CharacterSet(charactersIn: "/\\:?*\"<>|").union(.controlCharacters)
        let cleaned = text.components(separatedBy: blocked).joined(separator: " ")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        let name = String(cleaned.prefix(80)).trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? fallback : name
    }

    /// The files for these notes. Two videos with one title keep both, the second with its id on the end.
    public static func files(for entries: [Entry]) -> [File] {
        var used = Set<String>()
        var files: [File] = []
        for entry in entries {
            let folder = safeName(entry.topic ?? "", fallback: "Unsorted")
            let title = safeName(entry.video.title, fallback: "Video")
            var path = "\(folder)/\(title).md"
            if !used.insert(path.lowercased()).inserted {
                path = "\(folder)/\(title) (\(entry.video.id)).md"
                used.insert(path.lowercased())
            }
            files.append(File(path: path, text: entry.markdown))
        }
        return files
    }
}

import Foundation

/// The comment insights written for each video, kept in the profile's folder so they are there
/// when a video is opened again, however long after. They are the listener's own reading of a
/// moment in the comments, so nothing here expires and clearing history leaves them.
public enum CommentInsightStore {
    private static let name = "CommentInsights.json"

    public static func load(_ videoId: String, in directory: URL) -> String? {
        all(in: directory)[videoId]
    }

    public static func save(_ text: String, for videoId: String, in directory: URL) {
        var kept = all(in: directory)
        kept[videoId] = text
        guard let data = try? JSONEncoder().encode(kept) else { return }
        try? data.write(to: directory.appending(path: name), options: .atomic)
    }

    private static func all(in directory: URL) -> [String: String] {
        guard let data = try? Data(contentsOf: directory.appending(path: name)) else { return [:] }
        return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }
}

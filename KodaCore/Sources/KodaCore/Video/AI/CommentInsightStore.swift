import Foundation

/// What was written about one video's comments, and when.
public struct StoredInsight: Codable, Hashable, Sendable {
    public var text: String
    public var made: Date

    public init(text: String, made: Date) {
        self.text = text
        self.made = made
    }
}

/// The comment insights written for each video, kept in the profile's folder so they are there
/// when a video is opened again, however long after. They are the listener's own reading of a
/// moment in the comments, so nothing here expires and clearing history leaves them. When each was
/// written is kept beside them (`CommentInsightsMade.json`), so iCloud sync can tell the newer of two.
public enum CommentInsightStore {
    private static let name = "CommentInsights.json"
    private static let madeName = "CommentInsightsMade.json"

    public static func load(_ videoId: String, in directory: URL) -> String? {
        texts(in: directory)[videoId]
    }

    public static func save(_ text: String, for videoId: String, in directory: URL) {
        var kept = entries(in: directory)
        kept[videoId] = StoredInsight(text: text, made: Date())
        replace(with: kept, in: directory)
    }

    /// Every insight with when it was written; ones from before dates were kept count as the oldest.
    public static func entries(in directory: URL) -> [String: StoredInsight] {
        let made = (try? Data(contentsOf: directory.appending(path: madeName))).flatMap { try? JSONDecoder().decode([String: Date].self, from: $0) } ?? [:]
        return texts(in: directory).reduce(into: [:]) { $0[$1.key] = StoredInsight(text: $1.value, made: made[$1.key] ?? .distantPast) }
    }

    public static func replace(with entries: [String: StoredInsight], in directory: URL) {
        let texts = entries.mapValues(\.text)
        let made = entries.mapValues(\.made)
        if let data = try? JSONEncoder().encode(texts) { try? data.write(to: directory.appending(path: name), options: .atomic) }
        if let data = try? JSONEncoder().encode(made) { try? data.write(to: directory.appending(path: madeName), options: .atomic) }
    }

    private static func texts(in directory: URL) -> [String: String] {
        guard let data = try? Data(contentsOf: directory.appending(path: name)) else { return [:] }
        return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }
}

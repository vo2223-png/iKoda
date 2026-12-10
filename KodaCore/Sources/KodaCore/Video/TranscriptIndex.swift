import Foundation

/// A video's words, kept on the device so a phrase can be found again later: "that video where
/// he said …". One file per video in the profile's `Transcripts` folder, written only for videos
/// whose transcript the listener opened or the background crawl read (a video with no captions
/// is kept with no passages, so it isn't asked again), cleared with watch history.
public struct IndexedTranscript: Codable, Sendable {
    public struct Passage: Codable, Hashable, Sendable {
        public var start: TimeInterval
        public var text: String

        public init(start: TimeInterval, text: String) {
            self.start = start
            self.text = text
        }
    }

    public var video: Video
    public var added: Date
    public var passages: [Passage]

    public init(video: Video, added: Date = Date(), passages: [Passage]) {
        self.video = video
        self.added = added
        self.passages = passages
    }

    public init(video: Video, transcript: Transcript) {
        self.init(video: video, passages: transcript.paragraphs.map { .init(start: $0.start, text: $0.text) })
    }
}

public enum TranscriptIndex {
    /// Most videos kept; the one added longest ago is dropped past this.
    public static let limit = 3000
    /// Most passages shown for one video.
    public static let passagesPerVideo = 3

    /// A video and the passages that matched.
    public struct Hit: Identifiable, Sendable {
        public var video: Video
        public var passages: [IndexedTranscript.Passage]
        /// Every matching passage, though only the first few are kept in `passages`.
        public var count: Int
        public var id: String { video.id }
    }

    static func folder(in directory: URL) -> URL { directory.appending(path: "Transcripts", directoryHint: .isDirectory) }

    private static func file(_ videoId: String, in directory: URL) -> URL? {
        // Ids are YouTube's own, but a file name is never built from anything else.
        guard videoId.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) else { return nil }
        return folder(in: directory).appending(path: "\(videoId).json")
    }

    public static func save(_ transcript: IndexedTranscript, in directory: URL) {
        guard let url = file(transcript.video.id, in: directory), let data = try? JSONEncoder().encode(transcript) else { return }
        let manager = FileManager.default
        try? manager.createDirectory(at: folder(in: directory), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
        prune(in: directory)
    }

    public static func remove(_ videoId: String, in directory: URL) {
        if let url = file(videoId, in: directory) { try? FileManager.default.removeItem(at: url) }
    }

    /// The videos already kept, with or without words.
    public static func indexedIds(in directory: URL) -> Set<String> {
        Set(files(in: directory).map { $0.url.deletingPathExtension().lastPathComponent })
    }

    public static func clear(in directory: URL) {
        try? FileManager.default.removeItem(at: folder(in: directory))
    }

    private static func files(in directory: URL) -> [(url: URL, date: Date)] {
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder(in: directory), includingPropertiesForKeys: keys)) ?? []
        return urls.filter { $0.pathExtension == "json" }.map { url in
            (url, (try? url.resourceValues(forKeys: Set(keys)))?.contentModificationDate ?? .distantPast)
        }
    }

    private static func prune(in directory: URL) {
        let all = files(in: directory).sorted { $0.date > $1.date }
        for stale in all.dropFirst(limit) { try? FileManager.default.removeItem(at: stale.url) }
    }

    /// The videos whose words hold every word of `query` in one passage, most matching passages
    /// first, then newest. Case, accents and width are folded, as the library's search does.
    public static func search(_ query: String, in directory: URL) -> [Hit] {
        let words = LibrarySearch.words(query)
        guard !words.isEmpty else { return [] }
        var hits: [(hit: Hit, added: Date)] = []
        for file in files(in: directory) {
            guard let data = try? Data(contentsOf: file.url),
                  let transcript = try? JSONDecoder().decode(IndexedTranscript.self, from: data) else { continue }
            let matching = transcript.passages.filter { passage in
                let text = LibrarySearch.fold(passage.text)
                return words.allSatisfy { text.contains($0) }
            }
            guard !matching.isEmpty else { continue }
            hits.append((Hit(video: transcript.video, passages: Array(matching.prefix(passagesPerVideo)), count: matching.count),
                         transcript.added))
        }
        return hits.sorted { ($0.hit.count, $0.added) > ($1.hit.count, $1.added) }.map(\.hit)
    }
}

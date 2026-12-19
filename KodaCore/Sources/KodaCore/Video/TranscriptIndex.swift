import Foundation
import SQLite3

/// A video's words, kept on the device so a phrase can be found again later: "that video where
/// he said …". Written for videos whose transcript the listener opened or the background crawl
/// read (a video with no captions is kept with no passages, so it isn't asked again), cleared with
/// watch history.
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

/// The kept transcripts of a profile: one SQLite file (`Transcripts.sqlite`) with a full-text
/// index (FTS5, part of the system's SQLite) over the passages, so a search over thousands of
/// videos is a lookup rather than a read of every file. Words are matched whole or by their
/// beginning ("invest" finds "investing"), ignoring case and accents. A profile's earlier
/// one-file-per-video `Transcripts` folder is moved in the first time it's opened.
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

    /// A passage of a video, as a question's evidence.
    public struct Excerpt: Identifiable, Sendable, Hashable {
        public var video: Video
        public var start: TimeInterval
        public var text: String
        public var id: String { "\(video.id)@\(start)" }

        public init(video: Video, start: TimeInterval, text: String) {
            self.video = video
            self.start = start
            self.text = text
        }
    }

    // MARK: Writing

    public static func save(_ transcript: IndexedTranscript, in directory: URL) {
        guard validId(transcript.video.id), let data = try? JSONEncoder().encode(transcript.video),
              let db = Database(in: directory, create: true) else { return }
        db.transaction {
            db.run("DELETE FROM passage WHERE video = ?", [.text(transcript.video.id)])
            db.run("INSERT OR REPLACE INTO video(id, data, added) VALUES (?, ?, ?)",
                   [.text(transcript.video.id), .blob(data), .real(transcript.added.timeIntervalSince1970)])
            for passage in transcript.passages where !passage.text.isEmpty {
                db.run("INSERT INTO passage(video, start, text) VALUES (?, ?, ?)",
                       [.text(transcript.video.id), .real(passage.start), .text(passage.text)])
            }
            // Past the limit, the videos added longest ago go.
            let stale = "SELECT id FROM video ORDER BY added DESC LIMIT -1 OFFSET ?"
            db.run("DELETE FROM passage WHERE video IN (\(stale))", [.int(limit)])
            db.run("DELETE FROM video WHERE id IN (\(stale))", [.int(limit)])
        }
    }

    public static func remove(_ videoId: String, in directory: URL) {
        guard let db = Database(in: directory, create: false) else { return }
        db.transaction {
            db.run("DELETE FROM passage WHERE video = ?", [.text(videoId)])
            db.run("DELETE FROM video WHERE id = ?", [.text(videoId)])
        }
    }

    public static func clear(in directory: URL) {
        let manager = FileManager.default
        for suffix in ["", "-wal", "-shm"] {
            try? manager.removeItem(at: directory.appending(path: Database.fileName + suffix))
        }
        try? manager.removeItem(at: Database.legacyFolder(in: directory))
    }

    // MARK: Reading

    /// The videos already kept, with or without words.
    public static func indexedIds(in directory: URL) -> Set<String> {
        guard let db = Database(in: directory, create: false) else { return [] }
        var ids = Set<String>()
        db.query("SELECT id FROM video", []) { ids.insert($0.text(0)) }
        return ids
    }

    /// Every kept video with when it was first kept, newest first.
    public static func kept(in directory: URL) -> [(video: Video, added: Date)] {
        guard let db = Database(in: directory, create: false) else { return [] }
        var kept: [(video: Video, added: Date)] = []
        db.query("SELECT data, added FROM video ORDER BY added DESC", []) { row in
            if let video = try? JSONDecoder().decode(Video.self, from: row.data(0)) {
                kept.append((video, Date(timeIntervalSince1970: row.real(1))))
            }
        }
        return kept
    }

    /// A kept video, whatever was said in it.
    public static func video(_ videoId: String, in directory: URL) -> Video? {
        guard let db = Database(in: directory, create: false) else { return nil }
        return db.videos([videoId])[videoId]?.0
    }

    /// What was said in a kept video, in order; nil when it was never read, empty when it has no captions.
    public static func passages(of videoId: String, in directory: URL) -> [IndexedTranscript.Passage]? {
        guard let db = Database(in: directory, create: false) else { return nil }
        var known = false
        db.query("SELECT 1 FROM video WHERE id = ?", [.text(videoId)]) { _ in known = true }
        guard known else { return nil }
        var passages: [IndexedTranscript.Passage] = []
        db.query("SELECT start, text FROM passage WHERE video = ? ORDER BY start", [.text(videoId)]) {
            passages.append(.init(start: $0.real(0), text: $0.text(1)))
        }
        return passages
    }

    /// How many passages each kept video has; a video read but without captions has none.
    public static func passageCounts(in directory: URL) -> [String: Int] {
        guard let db = Database(in: directory, create: false) else { return [:] }
        var counts: [String: Int] = [:]
        db.query("SELECT v.id, COUNT(p.id) FROM video v LEFT JOIN passage p ON p.video = v.id GROUP BY v.id", []) {
            counts[$0.text(0)] = Int($0.real(1))
        }
        return counts
    }

    /// The videos with a passage holding every word of `query` (each word whole or its beginning),
    /// most matching passages first, then newest.
    public static func search(_ query: String, in directory: URL) -> [Hit] {
        guard let match = ftsQuery(query.split(whereSeparator: \.isWhitespace).map(String.init), joining: " ", prefixes: true),
              let db = Database(in: directory, create: false) else { return [] }
        // Best passages first; a cap keeps a word in half the library from reading all of it.
        var found: [String: [IndexedTranscript.Passage]] = [:]
        var order: [String] = []
        db.query("""
            SELECT p.video, p.start, p.text FROM passage_fts
            JOIN passage p ON p.id = passage_fts.rowid
            WHERE passage_fts MATCH ? ORDER BY passage_fts.rank LIMIT 3000
            """, [.text(match)]) { row in
            let id = row.text(0)
            if found[id] == nil { order.append(id) }
            found[id, default: []].append(.init(start: row.real(1), text: row.text(2)))
        }
        let videos = db.videos(order)
        let hits = order.compactMap { id -> (Hit, Date)? in
            guard let (video, added) = videos[id], let passages = found[id] else { return nil }
            let best = passages.prefix(passagesPerVideo).sorted { $0.start < $1.start }
            return (Hit(video: video, passages: best, count: passages.count), added)
        }
        return hits.sorted { ($0.0.count, $0.1) > ($1.0.count, $1.1) }.map(\.0)
    }

    /// The passages across every kept video that best answer a question, best first, no more than
    /// `perVideo` from one, and only from `videoIds` when given. Any of the question's words may match, the rarer ones counting more, so
    /// a question in a sentence finds its passages.
    public static func excerpts(for question: String, limit count: Int = 40, perVideo: Int = 4, videoIds: Set<String>? = nil,
                                excluding excluded: String? = nil, in directory: URL) -> [Excerpt] {
        let words = significantWords(question)
        guard let match = ftsQuery(words, joining: " OR ", prefixes: true),
              let db = Database(in: directory, create: false) else { return [] }
        var rows: [(id: String, start: TimeInterval, text: String)] = []
        var perId: [String: Int] = [:]
        db.query("""
            SELECT p.video, p.start, p.text FROM passage_fts
            JOIN passage p ON p.id = passage_fts.rowid
            WHERE passage_fts MATCH ? AND p.video <> ? ORDER BY passage_fts.rank LIMIT ?
            """, [.text(match), .text(excluded ?? ""), .int(videoIds == nil ? count * perVideo * 4 : 5000)]) { row in
            let id = row.text(0)
            guard videoIds?.contains(id) ?? true, perId[id, default: 0] < perVideo, rows.count < count else { return }
            perId[id, default: 0] += 1
            rows.append((id, row.real(1), row.text(2)))
        }
        let videos = db.videos(Array(Set(rows.map(\.id))))
        return rows.compactMap { row in
            videos[row.id].map { Excerpt(video: $0.0, start: row.start, text: row.text) }
        }
    }

    /// One passage from each of the kept videos that talk about the same things as `text` (a title and a
    /// summary), best match first, never the video itself.
    public static func related(to videoId: String, about text: String, limit: Int = 4, in directory: URL) -> [Excerpt] {
        // Reads past the first few rows, which one video with many matches could fill.
        Array(excerpts(for: text, limit: 40, perVideo: 1, excluding: videoId, in: directory).prefix(limit))
    }

    // MARK: Words

    /// Words too common to say what a question is about (English; the ranking discounts the
    /// common words of any language anyway).
    private static let filler: Set<String> = [
        "the", "and", "for", "with", "that", "this", "from", "about", "what", "when", "where", "which", "who", "whom",
        "why", "how", "did", "does", "was", "were", "are", "has", "have", "had", "they", "them", "their", "his", "her",
        "said", "say", "says", "anyone", "anything", "someone", "talk", "talked", "mention", "mentioned", "video", "videos",
        "any", "all", "can", "could", "would", "should", "you", "your", "there", "then", "than", "into", "out",
    ]

    /// The words of a question that say what it's about, folded, each once.
    static func significantWords(_ question: String) -> [String] {
        var seen = Set<String>()
        let words = LibrarySearch.fold(question).split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let kept = words.filter { $0.count >= 3 && !filler.contains($0) && seen.insert($0).inserted }
        return Array(kept.prefix(12))
    }

    /// An FTS5 query for `words`: each a quoted phrase, with `*` so a word's beginning matches.
    private static func ftsQuery(_ words: [String], joining joiner: String, prefixes: Bool) -> String? {
        let terms = words.compactMap { word -> String? in
            let cleaned = LibrarySearch.fold(word).filter { $0.isLetter || $0.isNumber }
            return cleaned.isEmpty ? nil : "\"\(cleaned)\"" + (prefixes && cleaned.count >= 3 ? " *" : "")
        }
        return terms.isEmpty ? nil : terms.joined(separator: joiner)
    }

    private static func validId(_ videoId: String) -> Bool {
        !videoId.isEmpty && videoId.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
    }
}

// MARK: - SQLite

private enum Bind {
    case text(String), real(Double), int(Int), blob(Data)
}

private struct Row {
    let statement: OpaquePointer

    func text(_ column: Int32) -> String { sqlite3_column_text(statement, column).map { String(cString: $0) } ?? "" }
    func real(_ column: Int32) -> Double { sqlite3_column_double(statement, column) }
    func data(_ column: Int32) -> Data {
        guard let bytes = sqlite3_column_blob(statement, column) else { return Data() }
        return Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, column)))
    }
}

/// One connection, opened for a call and closed after it: the work is short, and SQLite's WAL
/// mode lets a search read while the crawl writes.
private final class Database {
    static let fileName = "Transcripts.sqlite"
    static func legacyFolder(in directory: URL) -> URL { directory.appending(path: "Transcripts", directoryHint: .isDirectory) }

    private var handle: OpaquePointer?

    /// Nil when the file isn't there and `create` is false, or can't be opened.
    init?(in directory: URL, create: Bool) {
        let url = directory.appending(path: Self.fileName)
        let manager = FileManager.default
        let hasLegacy = manager.fileExists(atPath: Self.legacyFolder(in: directory).path)
        guard create || hasLegacy || manager.fileExists(atPath: url.path) else { return nil }
        try? manager.createDirectory(at: directory, withIntermediateDirectories: true)
        guard sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK else {
            sqlite3_close_v2(handle)
            return nil
        }
        sqlite3_busy_timeout(handle, 5000)
        run("PRAGMA journal_mode = WAL")
        run("PRAGMA synchronous = NORMAL")
        for statement in Self.schema { run(statement) }
        if hasLegacy { moveLegacy(from: Self.legacyFolder(in: directory)) }
    }

    deinit { sqlite3_close_v2(handle) }

    private static let schema = [
        "CREATE TABLE IF NOT EXISTS video(id TEXT PRIMARY KEY, data BLOB NOT NULL, added REAL NOT NULL)",
        "CREATE TABLE IF NOT EXISTS passage(id INTEGER PRIMARY KEY, video TEXT NOT NULL, start REAL NOT NULL, text TEXT NOT NULL)",
        "CREATE INDEX IF NOT EXISTS passage_video ON passage(video)",
        """
        CREATE VIRTUAL TABLE IF NOT EXISTS passage_fts USING fts5(
            text, content='passage', content_rowid='id', tokenize='unicode61 remove_diacritics 2')
        """,
        "CREATE TRIGGER IF NOT EXISTS passage_ai AFTER INSERT ON passage BEGIN INSERT INTO passage_fts(rowid, text) VALUES (new.id, new.text); END",
        """
        CREATE TRIGGER IF NOT EXISTS passage_ad AFTER DELETE ON passage BEGIN
            INSERT INTO passage_fts(passage_fts, rowid, text) VALUES ('delete', old.id, old.text);
        END
        """,
    ]

    @discardableResult
    func run(_ sql: String, _ binds: [Bind] = []) -> Bool {
        var ok = false
        query(sql, binds, ok: &ok) { _ in }
        return ok
    }

    func query(_ sql: String, _ binds: [Bind], row: (Row) -> Void) {
        var ok = false
        query(sql, binds, ok: &ok, row: row)
    }

    private func query(_ sql: String, _ binds: [Bind], ok: inout Bool, row: (Row) -> Void) {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return }
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (index, bind) in binds.enumerated() {
            let position = Int32(index + 1)
            switch bind {
            case .text(let value): sqlite3_bind_text(statement, position, value, -1, transient)
            case .real(let value): sqlite3_bind_double(statement, position, value)
            case .int(let value): sqlite3_bind_int64(statement, position, Int64(value))
            case .blob(let value):
                _ = value.withUnsafeBytes { sqlite3_bind_blob(statement, position, $0.baseAddress, Int32($0.count), transient) }
            }
        }
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: row(Row(statement: statement))
            case SQLITE_DONE:
                ok = true
                return
            default: return
            }
        }
    }

    /// Everything in one commit: a crash half way leaves the video as it was.
    func transaction(_ work: () -> Void) {
        guard run("BEGIN IMMEDIATE") else { return }
        work()
        run("COMMIT")
    }

    /// The videos with these ids, and when each was added.
    func videos(_ ids: [String]) -> [String: (Video, Date)] {
        var videos: [String: (Video, Date)] = [:]
        for id in ids {
            query("SELECT data, added FROM video WHERE id = ?", [.text(id)]) { row in
                if let video = try? JSONDecoder().decode(Video.self, from: row.data(0)) {
                    videos[id] = (video, Date(timeIntervalSince1970: row.real(1)))
                }
            }
        }
        return videos
    }

    /// The one-file-per-video index an earlier version kept: read in, then removed.
    private func moveLegacy(from folder: URL) {
        let manager = FileManager.default
        let urls = (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let decoder = JSONDecoder()
        transaction {
            for url in urls where url.pathExtension == "json" {
                guard let data = try? Data(contentsOf: url), let transcript = try? decoder.decode(IndexedTranscript.self, from: data),
                      let video = try? JSONEncoder().encode(transcript.video) else { continue }
                run("DELETE FROM passage WHERE video = ?", [.text(transcript.video.id)])
                run("INSERT OR REPLACE INTO video(id, data, added) VALUES (?, ?, ?)",
                    [.text(transcript.video.id), .blob(video), .real(transcript.added.timeIntervalSince1970)])
                for passage in transcript.passages where !passage.text.isEmpty {
                    run("INSERT INTO passage(video, start, text) VALUES (?, ?, ?)",
                        [.text(transcript.video.id), .real(passage.start), .text(passage.text)])
                }
            }
        }
        try? manager.removeItem(at: folder)
    }
}

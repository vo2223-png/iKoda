import Foundation

/// Watch history brought in from a Google Takeout export. It is kept apart from `Library.watched`,
/// which holds the last 200 videos with their places and summaries, because it can run to years:
/// one compact file per profile, read when it's needed, never synced. A video here has a title, a
/// channel and the day it was watched, nothing more (a Takeout file has no lengths or topics).
public struct HistoryArchive: Codable, Sendable, Equatable {
    public struct Entry: Identifiable, Codable, Hashable, Sendable {
        public var id: String
        public var title: String
        public var channel: String?
        public var channelID: String?
        /// The latest time it was watched.
        public var date: Date

        public init(id: String, title: String, channel: String? = nil, channelID: String? = nil, date: Date) {
            self.id = id
            self.title = title
            self.channel = channel
            self.channelID = channelID
            self.date = date
        }

        public var video: Video {
            Video(id: id, title: title, channel: channel.map { ChannelRef(id: channelID, name: $0) })
        }
    }

    /// One per video, the most recently watched first.
    public private(set) var entries: [Entry]

    public init(entries: [Entry] = []) {
        self.entries = entries
    }

    /// Adds what's new and keeps the later date of a video that is already here; returns how many
    /// videos weren't here before.
    @discardableResult
    public mutating func merge(_ incoming: [Entry]) -> Int {
        var byID = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var added = 0
        for entry in incoming {
            if let known = byID[entry.id] {
                if entry.date > known.date { byID[entry.id] = entry }
            } else {
                byID[entry.id] = entry
                added += 1
            }
        }
        entries = byID.values.sorted { ($0.date, $0.id) > ($1.date, $1.id) }
        return added
    }

    // MARK: Reading

    /// A month of the list, for its heading.
    public struct Month: Identifiable, Sendable {
        public let id: Int
        public let title: String
        public var entries: [Entry]
    }

    /// The entries under their month, in the order they come (newest first).
    public static func months(of entries: [Entry]) -> [Month] {
        let calendar = Calendar.current
        var result: [Month] = []
        for entry in entries {
            let parts = calendar.dateComponents([.year, .month], from: entry.date)
            let key = (parts.year ?? 0) * 100 + (parts.month ?? 0)
            if result.last?.id == key {
                result[result.count - 1].entries.append(entry)
            } else {
                result.append(Month(id: key, title: entry.date.formatted(.dateTime.month(.wide).year()), entries: [entry]))
            }
        }
        return result
    }

    /// The entries whose title or channel holds the text; all of them for none.
    public func entries(matching query: String) -> [Entry] {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return entries }
        return entries.filter { $0.title.localizedStandardContains(text) || ($0.channel?.localizedStandardContains(text) ?? false) }
    }

    // MARK: Storage

    private static func file(in directory: URL) -> URL { directory.appending(path: "history-archive.json") }

    /// What a profile's folder holds; empty when nothing was imported or the file can't be read.
    public static func load(from directory: URL) -> HistoryArchive {
        guard let data = try? Data(contentsOf: file(in: directory)),
              let archive = try? JSONDecoder().decode(HistoryArchive.self, from: data) else { return HistoryArchive() }
        return archive
    }

    public func save(to directory: URL) throws {
        try JSONEncoder().encode(self).write(to: Self.file(in: directory), options: .atomic)
    }

    public static func remove(from directory: URL) {
        try? FileManager.default.removeItem(at: file(in: directory))
    }

    // MARK: Importing

    public struct ImportSummary: Sendable, Equatable {
        /// Videos that weren't in the archive before.
        public var added: Int
        /// Videos in the archive now.
        public var total: Int
        /// Entries of the file that named no video.
        public var skipped: Int
        public var from: Date?
        public var to: Date?

        public var sentence: String {
            guard total > 0 else { return "That file holds no watched videos." }
            var text = added > 0
                ? "Added \(added.formatted()) \(added == 1 ? "video" : "videos")."
                : "Nothing new: every video in that file was already imported."
            if let from, let to {
                let range = from.formatted(.dateTime.month(.wide).year()) == to.formatted(.dateTime.month(.wide).year())
                    ? to.formatted(.dateTime.month(.wide).year())
                    : "\(from.formatted(.dateTime.month(.wide).year())) to \(to.formatted(.dateTime.month(.wide).year()))"
                text += " Earlier on YouTube now holds \(total.formatted()), from \(range)."
            }
            if skipped > 0 {
                text += " \(skipped.formatted()) \(skipped == 1 ? "entry" : "entries") named no video (removed videos, posts or music) and \(skipped == 1 ? "was" : "were") left out."
            }
            return text
        }
    }

    /// Reads a Takeout `watch-history.json` into the profile's folder. Heavy for a big file:
    /// call it off the main thread.
    public static func importTakeout(_ data: Data, into directory: URL) throws -> ImportSummary {
        let takeout = try TakeoutHistory.parse(data)
        var archive = load(from: directory)
        let added = archive.merge(takeout.entries)
        try archive.save(to: directory)
        return ImportSummary(added: added, total: archive.entries.count, skipped: takeout.skipped,
                             from: archive.entries.last?.date, to: archive.entries.first?.date)
    }
}

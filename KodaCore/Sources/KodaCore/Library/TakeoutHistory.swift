import Foundation

/// The watch history of a Google Takeout export (`watch-history.json`, from YouTube and YouTube
/// Music, History, in the JSON format): an entry for every time a video was watched.
public enum TakeoutHistory {
    public struct Result: Sendable {
        public var entries: [HistoryArchive.Entry]
        /// Entries that named no video: removed ones, posts, ads and music.
        public var skipped: Int
    }

    public enum ReadError: LocalizedError {
        case notAHistory

        public var errorDescription: String? {
            "That isn't a YouTube watch history. In Google Takeout choose only YouTube, then History, pick the JSON format, and choose the watch-history.json file."
        }
    }

    /// One entry as Takeout writes it. Every field is optional and a wrong type is no error: the
    /// file comes from outside, and one odd entry mustn't lose the rest.
    private struct Item: Decodable {
        var title: String?
        var titleUrl: String?
        var time: String?
        var subtitles: [Subtitle]?

        struct Subtitle: Decodable {
            var name: String?
            var url: String?

            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: Keys.self)
                name = try? c.decode(String.self, forKey: .name)
                url = try? c.decode(String.self, forKey: .url)
            }

            enum Keys: String, CodingKey { case name, url }
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            title = try? c.decode(String.self, forKey: .title)
            titleUrl = try? c.decode(String.self, forKey: .titleUrl)
            time = try? c.decode(String.self, forKey: .time)
            subtitles = try? c.decode([Subtitle].self, forKey: .subtitles)
        }

        enum Keys: String, CodingKey { case title, titleUrl, time, subtitles }
    }

    public static func parse(_ data: Data) throws -> Result {
        guard let items = try? JSONDecoder().decode([Item].self, from: data) else { throw ReadError.notAHistory }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()

        struct Raw {
            var id: String
            var title: String
            var channel: String?
            var channelID: String?
            var date: Date
        }
        var raw: [Raw] = []
        var skipped = 0
        for item in items {
            guard let id = item.titleUrl.flatMap(videoID), let title = item.title,
                  let date = item.time.flatMap({ fractional.date(from: $0) ?? plain.date(from: $0) }) else {
                skipped += 1
                continue
            }
            let channel = item.subtitles?.first
            raw.append(Raw(id: id, title: title, channel: channel?.name, channelID: channel?.url.flatMap(channelID), date: date))
        }

        let prefix = watchedPrefix(raw.map(\.title))
        let entries = raw.map { entry -> HistoryArchive.Entry in
            var title = entry.title.hasPrefix(prefix) ? String(entry.title.dropFirst(prefix.count)) : entry.title
            // A removed video is named by its address.
            if title.hasPrefix("http") { title = "Unavailable video" }
            return HistoryArchive.Entry(id: entry.id, title: title, channel: entry.channel, channelID: entry.channelID, date: entry.date)
        }
        return Result(entries: entries, skipped: skipped)
    }

    /// The video a YouTube address opens (a watch page or a Short), nil for anything else,
    /// including YouTube Music.
    static func videoID(_ address: String) -> String? {
        guard let url = URL(string: address), let host = url.host?.lowercased(),
              host == "youtube.com" || host.hasSuffix(".youtube.com") && host != "music.youtube.com" || host == "youtu.be" else { return nil }
        if host == "youtu.be" { return clean(url.lastPathComponent) }
        let parts = url.pathComponents
        if parts.count >= 3, parts[1] == "shorts" { return clean(parts[2]) }
        guard url.path == "/watch" else { return nil }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "v" }?.value.flatMap(clean)
    }

    private static func clean(_ id: String) -> String? {
        id.count == 11 && id.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" } ? id : nil
    }

    /// The `UC…` of a channel address.
    static func channelID(_ address: String) -> String? {
        let parts = URL(string: address)?.pathComponents ?? []
        guard let at = parts.firstIndex(of: "channel"), parts.indices.contains(at + 1) else { return nil }
        return parts[at + 1]
    }

    /// What every entry's title starts with before the video's own: "Watched " in English, and in
    /// the language of the account's own wording otherwise ("Angesehen: "), found as what the
    /// titles share when there are enough of them to be sure.
    static func watchedPrefix(_ titles: [String]) -> String {
        guard !titles.isEmpty else { return "" }
        if titles.filter({ $0.hasPrefix("Watched ") }).count * 2 >= titles.count { return "Watched " }
        guard titles.count >= 20, var common = titles.first else { return "" }
        for title in titles.dropFirst() {
            common = common.commonPrefix(with: title)
            if common.isEmpty { return "" }
        }
        // "Angesehen: " ends at its colon, which titles that share a first word can't move; wording
        // without one ("Vous avez regardé ") ends at the last space they all share.
        let prefix: String
        if let colon = common.range(of: ": ") {
            prefix = String(common[..<colon.upperBound])
        } else if let end = common.lastIndex(of: " ") {
            prefix = String(common[...end])
        } else {
            return ""
        }
        return (3...30).contains(prefix.count) ? prefix : ""
    }
}

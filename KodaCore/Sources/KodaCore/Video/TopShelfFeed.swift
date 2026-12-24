import Foundation

/// What the Apple TV app leaves for its Top Shelf extension: the videos left unfinished, newest first.
/// The app writes it into the shared app group when it goes to the background; the extension reads it
/// when the home screen shows. Each card carries a link that opens the video where it was left.
nonisolated public struct TopShelfFeed: Codable, Sendable, Equatable {
    public struct Item: Codable, Sendable, Equatable, Identifiable {
        public var id: String
        public var title: String
        public var channel: String?
        public var image: URL
        /// Where it was left, in seconds.
        public var start: TimeInterval
        /// How much of it has been watched, 0 to 1.
        public var fraction: Double

        public init(id: String, title: String, channel: String? = nil, image: URL, start: TimeInterval, fraction: Double) {
            self.id = id
            self.title = title
            self.channel = channel
            self.image = image
            self.start = start
            self.fraction = fraction
        }
    }

    public var items: [Item]
    /// The favorite channels' latest uploads, shown above the unfinished videos. Optional, so a feed
    /// written before there was such a thing still reads.
    public var fresh: [Item]?

    public init(items: [Item], fresh: [Item]? = nil) {
        self.items = items
        self.fresh = fresh
    }

    /// The app group both the Apple TV app and its Top Shelf extension belong to.
    public static let group = "group.com.vullnetosmani.koda"
    static let fileName = "topshelf.json"
    /// The link scheme the Apple TV app opens: `kodatv://play?v=<video id>&t=<seconds>`.
    public static let scheme = "kodatv"

    public static var fileURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?.appendingPathComponent(fileName)
    }

    /// The feed in the app group; empty when none was written.
    public static func read() -> TopShelfFeed {
        guard let url = fileURL, let data = try? Data(contentsOf: url), let feed = try? JSONDecoder().decode(TopShelfFeed.self, from: data) else {
            return TopShelfFeed(items: [])
        }
        return feed
    }

    @discardableResult
    public func write() -> Bool {
        guard let url = Self.fileURL, let data = try? JSONEncoder().encode(self) else { return false }
        return (try? data.write(to: url, options: .atomic)) != nil
    }

    public static func link(videoID: String, start: TimeInterval) -> URL {
        var parts = URLComponents()
        parts.scheme = scheme
        parts.host = "play"
        parts.queryItems = [URLQueryItem(name: "v", value: videoID), URLQueryItem(name: "t", value: String(Int(max(0, start))))]
        return parts.url ?? URL(string: "\(scheme)://play")!
    }

    /// The video and start a link from `link(videoID:start:)` names.
    public static func parse(_ url: URL) -> (videoID: String, start: TimeInterval)? {
        guard url.scheme == scheme, url.host == "play",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let id = items.first(where: { $0.name == "v" })?.value, !id.isEmpty else { return nil }
        let start = items.first { $0.name == "t" }?.value.flatMap(TimeInterval.init) ?? 0
        return (id, max(0, start))
    }
}

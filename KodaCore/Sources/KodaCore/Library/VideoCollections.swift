import Foundation

/// A playlist of videos made here: it needs no account, mixes any channels, and goes between
/// devices with the library.
public struct VideoPlaylist: Identifiable, Hashable, Codable, Sendable {
    public let id: UUID
    public var name: String
    public var videos: [Video]
    public var created: Date
    public var modified: Date

    public init(id: UUID = UUID(), name: String, videos: [Video] = [], created: Date = Date()) {
        self.id = id
        self.name = name
        self.videos = videos
        self.created = created
        modified = created
    }
}

/// A Watch Later video the listener set aside: out of the list, not deleted.
public struct SetAsideVideo: Identifiable, Hashable, Codable, Sendable {
    public var video: Video
    public var date: Date
    public var id: String { video.id }

    public init(video: Video, date: Date = Date()) {
        self.video = video
        self.date = date
    }
}

/// Which kept videos to bring back on Home: ones never watched, kept a while ago, with those that
/// have a summary first, and a different few each day so the same ones don't sit there.
public enum Resurface {
    public static let minimumAge: TimeInterval = 14 * 24 * 3600

    public static func pick(from kept: [(video: Video, added: Date)], watched: Set<String>, setAside: Set<String>,
                            summarized: Set<String>, now: Date = Date(), limit: Int = 8,
                            calendar: Calendar = .current) -> [Video] {
        let candidates = kept
            .filter { !watched.contains($0.video.id) && !setAside.contains($0.video.id) && !$0.video.isLive
                && now.timeIntervalSince($0.added) >= minimumAge }
            .sorted { $0.added < $1.added }
            .map(\.video)
        let withSummary = candidates.filter { summarized.contains($0.id) }
        let pool = withSummary.isEmpty ? candidates : withSummary
        guard !pool.isEmpty else { return [] }
        let day = calendar.ordinality(of: .day, in: .era, for: now) ?? 0
        let start = day % pool.count
        return Array((pool[start...] + pool[..<start]).prefix(limit))
    }
}

/// A saved filter over the videos Koda has read, kept up to date by being asked again each time.
public struct SmartList: Identifiable, Hashable, Codable, Sendable {
    public let id: UUID
    public var name: String
    /// The subjects it takes; none means any.
    public var topics: [String]
    public var minMinutes: Int?
    public var maxMinutes: Int?
    public var unwatchedOnly: Bool
    /// Only videos whose captions are read and that have no summary yet.
    public var withoutSummary: Bool
    /// Shown on the Apple TV's Home. Optional, so lists saved before there was such a thing still read.
    public var pinned: Bool?
    public var modified: Date

    public init(id: UUID = UUID(), name: String, topics: [String] = [], minMinutes: Int? = nil, maxMinutes: Int? = nil,
                unwatchedOnly: Bool = false, withoutSummary: Bool = false, modified: Date = Date()) {
        self.id = id
        self.name = name
        self.topics = topics
        self.minMinutes = minMinutes
        self.maxMinutes = maxMinutes
        self.unwatchedOnly = unwatchedOnly
        self.withoutSummary = withoutSummary
        self.modified = modified
    }

    /// A live stream or a video of unknown length has no length to match, so a length leaves it out.
    public func includes(_ video: Video, digest: VideoDigest?, watched: Bool) -> Bool {
        if unwatchedOnly, watched { return false }
        if withoutSummary, digest != nil { return false }
        if !topics.isEmpty, !(digest.map { topics.contains($0.topic) } ?? false) { return false }
        if minMinutes != nil || maxMinutes != nil {
            guard !video.isLive, let duration = video.duration else { return false }
            if let minMinutes, duration < TimeInterval(minMinutes * 60) { return false }
            if let maxMinutes, duration >= TimeInterval(maxMinutes * 60) { return false }
        }
        return true
    }

    /// The lengths an editor offers.
    public enum Length: String, CaseIterable, Identifiable, Sendable {
        case any, under10, under20, between20and45, over45
        public var id: Self { self }
        public var title: String {
            switch self {
            case .any: "Any Length"
            case .under10: "Under 10 Minutes"
            case .under20: "Under 20 Minutes"
            case .between20and45: "20 to 45 Minutes"
            case .over45: "Over 45 Minutes"
            }
        }
        var range: (min: Int?, max: Int?) {
            switch self {
            case .any: (nil, nil)
            case .under10: (nil, 10)
            case .under20: (nil, 20)
            case .between20and45: (20, 45)
            case .over45: (45, nil)
            }
        }
    }

    /// The offered length its minutes stand for; any other pair of minutes reads as any.
    public var length: Length {
        get { Length.allCases.first { $0.range == (minMinutes, maxMinutes) } ?? .any }
        set { (minMinutes, maxMinutes) = newValue.range }
    }

    /// "Business · unwatched · under 20 min": what the list asks for, for under its name.
    public var criteria: String {
        var parts: [String] = []
        if !topics.isEmpty { parts.append(topics.joined(separator: " or ")) }
        if withoutSummary { parts.append("no summary yet") }
        if unwatchedOnly { parts.append("unwatched") }
        switch (minMinutes, maxMinutes) {
        case let (min?, max?): parts.append("\(min) to \(max) min")
        case let (min?, nil): parts.append("over \(min) min")
        case let (nil, max?): parts.append("under \(max) min")
        default: break
        }
        return parts.isEmpty ? "Every video read" : parts.joined(separator: " · ")
    }
}

// MARK: - Library

extension Library {
    // MARK: Playlists of videos

    public func videoPlaylist(_ id: UUID) -> VideoPlaylist? { videoPlaylists.first { $0.id == id } }

    @discardableResult
    public func createVideoPlaylist(named name: String, videos: [Video] = [], at date: Date = Date()) -> VideoPlaylist {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let playlist = VideoPlaylist(name: trimmed.isEmpty ? "New Playlist" : trimmed, videos: Self.unique(videos), created: date)
        videoPlaylists.insert(playlist, at: 0)
        save()
        return playlist
    }

    public func renameVideoPlaylist(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        editVideoPlaylist(id) { $0.name = trimmed }
    }

    public func deleteVideoPlaylist(_ id: UUID) {
        videoPlaylists.removeAll { $0.id == id }
        save()
    }

    public func isInVideoPlaylist(_ videoId: String, _ id: UUID) -> Bool {
        videoPlaylist(id)?.videos.contains { $0.id == videoId } ?? false
    }

    /// Adds the video at the end, or takes it out when it is already there.
    public func toggle(_ video: Video, inVideoPlaylist id: UUID) {
        editVideoPlaylist(id) { playlist in
            if let index = playlist.videos.firstIndex(where: { $0.id == video.id }) {
                playlist.videos.remove(at: index)
            } else {
                playlist.videos.append(video)
            }
        }
    }

    public func remove(videoId: String, fromVideoPlaylist id: UUID) {
        editVideoPlaylist(id) { $0.videos.removeAll { $0.id == videoId } }
    }

    public func moveVideos(fromOffsets source: IndexSet, toOffset destination: Int, inVideoPlaylist id: UUID) {
        editVideoPlaylist(id) { playlist in
            let valid = source.filter { playlist.videos.indices.contains($0) }
            guard !valid.isEmpty else { return }
            let moving = valid.map { playlist.videos[$0] }
            let insertAt = min(max(destination, 0), playlist.videos.count) - valid.filter { $0 < destination }.count
            for index in valid.reversed() { playlist.videos.remove(at: index) }
            playlist.videos.insert(contentsOf: moving, at: insertAt)
        }
    }

    private func editVideoPlaylist(_ id: UUID, _ change: (inout VideoPlaylist) -> Void) {
        guard let index = videoPlaylists.firstIndex(where: { $0.id == id }) else { return }
        change(&videoPlaylists[index])
        videoPlaylists[index].modified = Date()
        save()
    }

    private static func unique(_ videos: [Video]) -> [Video] {
        var seen = Set<String>()
        return videos.filter { seen.insert($0.id).inserted }
    }

    // MARK: Set aside

    public func isSetAside(_ videoId: String) -> Bool { setAside.contains { $0.id == videoId } }

    public func setAside(_ video: Video, at date: Date = Date()) {
        guard !isSetAside(video.id) else { return }
        setAside.insert(SetAsideVideo(video: video, date: date), at: 0)
        save()
    }

    public func restore(setAside videoId: String) {
        guard isSetAside(videoId) else { return }
        setAside.removeAll { $0.id == videoId }
        save()
    }

    // MARK: Favorite channels

    public func isFavoriteChannel(_ id: String?) -> Bool { id.map(favoriteChannels.contains) ?? false }

    /// Star a channel, or take the star off.
    public func toggleFavoriteChannel(_ id: String) {
        if let index = favoriteChannels.firstIndex(of: id) {
            favoriteChannels.remove(at: index)
        } else {
            favoriteChannels.insert(id, at: 0)
        }
        save()
    }

    // MARK: Smart lists

    /// Adds a list, or replaces the one with its id.
    public func save(smartList list: SmartList) {
        var list = list
        list.modified = Date()
        if let index = smartLists.firstIndex(where: { $0.id == list.id }) {
            smartLists[index] = list
        } else {
            smartLists.append(list)
        }
        save()
    }

    public func deleteSmartList(_ id: UUID) {
        smartLists.removeAll { $0.id == id }
        save()
    }
}

/// One search over what the library keeps about videos: titles, channels, summaries and points,
/// and the moments saved from them. Every word has to be found, in any order, ignoring case and accents.
public enum VideoLibrarySearch {
    public static func words(_ query: String) -> [String] {
        query.split(whereSeparator: \.isWhitespace).map { String($0).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
    }

    private static func contains(_ haystack: String, _ words: [String]) -> Bool {
        let text = haystack.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        return words.allSatisfy { text.contains($0) }
    }

    public static func videos(matching query: String, in videos: [Video], digests: [String: VideoDigest], limit: Int = 30) -> [Video] {
        let words = words(query)
        guard !words.isEmpty else { return [] }
        var found: [Video] = []
        for video in videos {
            var text = video.title + " " + (video.channel?.name ?? "")
            if let digest = digests[video.id] { text += " " + digest.summary + " " + digest.topic + " " + digest.points.map(\.text).joined(separator: " ") }
            if contains(text, words) {
                found.append(video)
                if found.count == limit { break }
            }
        }
        return found
    }

    public static func moments(matching query: String, in moments: [SavedMoment]) -> [SavedMoment] {
        let words = words(query)
        guard !words.isEmpty else { return [] }
        return moments.filter { contains($0.quote + " " + $0.note + " " + $0.video.title, words) }
    }
}

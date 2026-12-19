import Foundation

/// What a list of videos with summaries is narrowed to: one subject, one length, or both.
public struct DigestFilter: Equatable, Sendable {
    public enum Length: String, CaseIterable, Sendable {
        case short, medium, long

        public func contains(_ duration: TimeInterval) -> Bool {
            switch self {
            case .short: duration < 15 * 60
            case .medium: duration >= 15 * 60 && duration < 45 * 60
            case .long: duration >= 45 * 60
            }
        }
    }

    public var topic: String?
    public var length: Length?
    /// "I have 20 minutes": videos shorter than this.
    public var maxMinutes: Int?

    public init(topic: String? = nil, length: Length? = nil, maxMinutes: Int? = nil) {
        self.topic = topic
        self.length = length
        self.maxMinutes = maxMinutes
    }

    public var isEmpty: Bool { topic == nil && length == nil && maxMinutes == nil }

    /// A video with no summary has no topic, so a topic leaves it out; a live stream or one of
    /// unknown length has no length to match.
    public func includes(_ video: Video, digest: VideoDigest?) -> Bool {
        if let topic, digest?.topic != topic { return false }
        if let length {
            guard !video.isLive, let duration = video.duration, length.contains(duration) else { return false }
        }
        if let maxMinutes {
            guard !video.isLive, let duration = video.duration, duration < TimeInterval(maxMinutes * 60) else { return false }
        }
        return true
    }

    public func apply(to videos: [Video], digests: [String: VideoDigest]) -> [Video] {
        isEmpty ? videos : videos.filter { includes($0, digest: digests[$0.id]) }
    }
}

/// The videos of one subject; nil is those without a summary yet.
public struct DigestGroup: Equatable, Sendable {
    public var topic: String?
    public var videos: [Video]
}

extension VideoDigester {
    /// The videos by subject, the biggest group first, "Other" and then what has no summary last.
    public static func grouped(_ videos: [Video], digests: [String: VideoDigest]) -> [DigestGroup] {
        var groups: [String?: [Video]] = [:]
        for video in videos { groups[digests[video.id]?.topic, default: []].append(video) }
        func rank(_ topic: String?) -> Int { topic == nil ? 2 : topic == "Other" ? 1 : 0 }
        return groups
            .map { DigestGroup(topic: $0.key, videos: $0.value) }
            .sorted { a, b in
                if rank(a.topic) != rank(b.topic) { return rank(a.topic) < rank(b.topic) }
                if a.videos.count != b.videos.count { return a.videos.count > b.videos.count }
                return (a.topic ?? "") < (b.topic ?? "")
            }
    }

    /// The subjects in `videos` with how many each has, in the order `grouped` gives.
    public static func topicCounts(in videos: [Video], digests: [String: VideoDigest]) -> [(topic: String, count: Int)] {
        grouped(videos, digests: digests).compactMap { group in group.topic.map { ($0, group.videos.count) } }
    }
}

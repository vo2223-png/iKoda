import Foundation

/// Where watching time went, worked out from what the library keeps: how far each watched video got,
/// its channel, and the topic of its summary. Time is how far each video was played, not how long
/// it was on, so it counts what was watched and not what was skipped.
public struct VideoInsights: Equatable, Sendable {
    public struct Share: Equatable, Sendable, Identifiable {
        public var name: String
        public var seconds: TimeInterval
        public var videos: Int
        public var id: String { name }
    }

    public var videosWatched = 0
    public var totalSeconds: TimeInterval = 0
    /// Time in videos whose progress was dated in the last thirty days; progress kept before dates were recorded isn't in it.
    public var recentSeconds: TimeInterval = 0
    public var topics: [Share] = []
    public var channels: [Share] = []
    /// Watched videos with no summary, so with no topic to count them under.
    public var withoutTopic = 0

    public static func make(watched: [Video], progress: [String: VideoProgress], digests: [String: VideoDigest],
                            now: Date = Date(), topLimit: Int = 5) -> VideoInsights {
        var result = VideoInsights()
        var byTopic: [String: Share] = [:], byChannel: [String: Share] = [:]
        let recentStart = now.addingTimeInterval(-30 * 24 * 3600)
        result.videosWatched = watched.count
        for video in watched {
            let played = progress[video.id].map { min(max(0, $0.position), $0.duration > 0 ? $0.duration : $0.position) } ?? 0
            result.totalSeconds += played
            if let updated = progress[video.id]?.updated, updated >= recentStart { result.recentSeconds += played }
            if let topic = digests[video.id]?.topic, !topic.isEmpty {
                var share = byTopic[topic] ?? Share(name: topic, seconds: 0, videos: 0)
                share.seconds += played
                share.videos += 1
                byTopic[topic] = share
            } else {
                result.withoutTopic += 1
            }
            if let channel = video.channel?.name, !channel.isEmpty {
                var share = byChannel[channel] ?? Share(name: channel, seconds: 0, videos: 0)
                share.seconds += played
                share.videos += 1
                byChannel[channel] = share
            }
        }
        func top(_ shares: [String: Share]) -> [Share] {
            shares.values.sorted { ($0.seconds, $0.videos, $1.name) > ($1.seconds, $1.videos, $0.name) }.prefix(topLimit).map { $0 }
        }
        result.topics = top(byTopic)
        result.channels = top(byChannel)
        return result
    }

    /// "3h 12m", "45m": at least a minute.
    public static func format(_ seconds: TimeInterval) -> String {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .abbreviated
        formatter.allowedUnits = seconds >= 3600 ? [.hour, .minute] : [.minute]
        formatter.zeroFormattingBehavior = .dropAll
        return formatter.string(from: max(60, seconds)) ?? ""
    }
}

/// Which videos go in the watch history on their own for a profile that records only subscribed
/// channels, on every device. The listener's switch for one video overrides it.
nonisolated public enum HistoryRule {
    /// A video already in the history keeps its place; where it can't be told (the subscriptions
    /// not loaded, no channel named) it is recorded.
    public static func records(_ video: Video, subscribed: [ChannelRef], watched: [Video]) -> Bool {
        guard !subscribed.isEmpty, let channel = video.channel else { return true }
        return watched.contains { $0.id == video.id } || subscribed.contains { $0.isSame(as: channel) }
    }
}

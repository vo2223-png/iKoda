import Foundation

extension SponsorSegment.Category {
    /// The kinds jumped over: what isn't the video itself. Intros and outros play.
    public static let skipped: Set<SponsorSegment.Category> = [.sponsor, .selfpromo, .interaction]
}

/// The parts of a video jumped over as it plays, each of them once: going back to one plays it.
public struct SponsorSkips: Sendable {
    private let segments: [SponsorSegment]
    private var passed: Set<String> = []

    public init(_ segments: [SponsorSegment] = []) {
        self.segments = segments.filter { SponsorSegment.Category.skipped.contains($0.category) }
    }

    /// The part to leave now that the video is at `time`, given once. One about to end isn't worth a jump.
    public mutating func leave(at time: TimeInterval) -> SponsorSegment? {
        guard let segment = segments.first(where: { time >= $0.start && time < $0.end - 0.5 && !passed.contains($0.id) }) else { return nil }
        passed.insert(segment.id)
        return segment
    }

    /// The viewer chose to go to `time`: a part there plays.
    public mutating func allow(at time: TimeInterval) {
        for segment in segments where time >= segment.start && time < segment.end { passed.insert(segment.id) }
    }
}

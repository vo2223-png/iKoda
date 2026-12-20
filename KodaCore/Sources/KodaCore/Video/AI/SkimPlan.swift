import Foundation

/// The parts of a video worth playing when short of time: the passages behind its summary's main points,
/// less the sponsor parts. Skimming plays these and jumps over what lies between.
nonisolated public struct SkimPlan: Equatable, Sendable {
    /// What a player should do at a given moment of a skim.
    public enum Step: Equatable, Sendable {
        /// Inside a passage: keep playing.
        case play
        /// In a gap: go to where the next passage starts.
        case jump(TimeInterval)
        /// Past the last passage.
        case finished
    }

    /// The passages, in order and apart.
    public let segments: [ClosedRange<TimeInterval>]

    /// A passage starts a few seconds before its point, and lasts until the next point or `longest` seconds.
    /// Pieces under `shortest` seconds, or inside `skipping`, are dropped.
    public init(points: [TimeInterval], duration: TimeInterval, skipping: [ClosedRange<TimeInterval>] = [],
                longest: TimeInterval = 120, lead: TimeInterval = 4, shortest: TimeInterval = 6) {
        let starts = points.filter { $0 >= 0 && $0 < duration }.sorted()
        var spans: [ClosedRange<TimeInterval>] = []
        for (index, point) in starts.enumerated() {
            let next = index + 1 < starts.count ? starts[index + 1] : duration
            let low = max(0, point - lead), high = min(next, point + longest)
            guard high > low else { continue }
            if let last = spans.last, low <= last.upperBound + 1 {
                spans[spans.count - 1] = last.lowerBound...max(last.upperBound, high)
            } else {
                spans.append(low...high)
            }
        }
        var pieces = spans
        for skip in skipping.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            pieces = pieces.flatMap { piece -> [ClosedRange<TimeInterval>] in
                guard piece.overlaps(skip) else { return [piece] }
                var kept: [ClosedRange<TimeInterval>] = []
                if skip.lowerBound > piece.lowerBound { kept.append(piece.lowerBound...skip.lowerBound) }
                if skip.upperBound < piece.upperBound { kept.append(skip.upperBound...piece.upperBound) }
                return kept
            }
        }
        segments = pieces.filter { $0.upperBound - $0.lowerBound >= shortest }
    }

    public var isEmpty: Bool { segments.isEmpty }

    /// Seconds the skim plays.
    public var total: TimeInterval { segments.reduce(0) { $0 + $1.upperBound - $1.lowerBound } }

    public func step(at time: TimeInterval) -> Step {
        if segments.contains(where: { $0.contains(time) }) { return .play }
        if let next = segments.first(where: { $0.lowerBound > time }) { return .jump(next.lowerBound) }
        return .finished
    }
}

import Foundation

/// How far each video got on the Apple TV. It has its own file beside the library rather than a place in
/// it: the library syncs with the iPhone and iPad, and the TV's positions must neither reach them nor be
/// moved by theirs. Each profile has its own file, so a guest's goes with its folder.
public nonisolated struct TVProgress: Codable, Sendable {
    public private(set) var positions: [String: VideoProgress]

    public init(positions: [String: VideoProgress] = [:]) {
        self.positions = positions
    }

    public subscript(id: String) -> VideoProgress? { positions[id] }

    /// Records where a video was left on this Apple TV.
    public mutating func set(_ position: TimeInterval, of duration: TimeInterval, for id: String, now: Date = Date()) {
        guard duration > 0, position.isFinite else { return }
        positions[id] = VideoProgress(position: min(max(0, position), duration), duration: duration,
                                      device: "Apple TV", updated: now)
    }

    /// The videos played on this Apple TV after `cutoff`.
    public func played(since cutoff: Date) -> Set<String> {
        Set(positions.compactMap { id, progress in
            guard let updated = progress.updated, updated > cutoff else { return nil }
            return id
        })
    }

    private static func file(in folder: URL) -> URL { folder.appending(path: "tv-progress.json") }

    /// The profile's saved positions. With no file yet, what this Apple TV wrote into the library before
    /// it had its own is carried over, so nothing already played here starts again.
    public static func load(in folder: URL, carryingOver legacy: [String: VideoProgress]) -> TVProgress {
        if let data = try? Data(contentsOf: file(in: folder)),
           let saved = try? JSONDecoder().decode(TVProgress.self, from: data) {
            return saved
        }
        return TVProgress(positions: legacy.filter { $0.value.device == "Apple TV" && $0.value.updated != nil })
    }

    public func save(in folder: URL) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        try? data.write(to: Self.file(in: folder), options: .atomic)
    }
}

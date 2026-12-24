import CryptoKit
import Foundation

/// The iPhone as a remote for an Apple TV it has paired with: it asks what is playing, or tells it
/// something, and the TV answers with what is playing now. Both ways are sealed with the pairing's key.
nonisolated public extension TVLink {
    static let remoteServiceType = "_kodaremote._tcp"

    enum RemoteAction: Codable, Sendable, Equatable {
        case status, togglePlayback, next
        case skip(TimeInterval)
        case speed(Float)
        /// Plays it after what is on, or at once when nothing is.
        case enqueue(Video)
        case remove(videoID: String)
        case search(String)
    }

    struct RemoteStatus: Codable, Sendable, Equatable {
        public var playing: Video?
        public var time: TimeInterval
        public var duration: TimeInterval
        public var isPlaying: Bool
        public var speed: Float
        public var queue: [Video]
        /// The TV is waiting for a profile's PIN, and does nothing until it has it.
        public var isLocked: Bool

        public init(playing: Video? = nil, time: TimeInterval = 0, duration: TimeInterval = 0, isPlaying: Bool = false,
                    speed: Float = 1, queue: [Video] = [], isLocked: Bool = false) {
            self.playing = playing
            self.time = time
            self.duration = duration
            self.isPlaying = isPlaying
            self.speed = speed
            self.queue = queue
            self.isLocked = isLocked
        }
    }

    private struct RemoteCommand: Codable {
        var action: RemoteAction
        var sent: Date
    }

    private static var remoteInfo: String { "koda-remote-1" }
    private static var statusInfo: String { "koda-remote-status-1" }

    static func sealRemote(_ action: RemoteAction, key: Data, now: Date = Date()) throws -> Data {
        try sealed(RemoteCommand(action: action, sent: now), key: key, info: remoteInfo)
    }

    /// The action, if one of `keys` opens it and it is recent, with that key, to seal the answer with.
    static func openRemote(_ data: Data, keys: [Data], now: Date = Date()) throws -> (action: RemoteAction, key: Data) {
        for key in keys {
            guard let command: RemoteCommand = opened(data, key: key, info: remoteInfo) else { continue }
            guard abs(now.timeIntervalSince(command.sent)) <= 60 else { throw Failure.stale }
            return (command.action, key)
        }
        throw Failure.cannotOpen
    }

    static func sealStatus(_ status: RemoteStatus, key: Data) throws -> Data { try sealed(status, key: key, info: statusInfo) }

    static func openStatus(_ data: Data, key: Data) throws -> RemoteStatus {
        guard let status: RemoteStatus = opened(data, key: key, info: statusInfo) else { throw Failure.cannotOpen }
        return status
    }

    private static func sealed(_ value: some Encodable, key: Data, info: String) throws -> Data {
        guard let box = try AES.GCM.seal(JSONEncoder().encode(value), using: cipher(key, info: info)).combined else { throw Failure.cannotOpen }
        return box
    }

    private static func opened<T: Decodable>(_ data: Data, key: Data, info: String) -> T? {
        guard let box = try? AES.GCM.SealedBox(combined: data), let plain = try? AES.GCM.open(box, using: cipher(key, info: info)) else { return nil }
        return try? JSONDecoder().decode(T.self, from: plain)
    }
}

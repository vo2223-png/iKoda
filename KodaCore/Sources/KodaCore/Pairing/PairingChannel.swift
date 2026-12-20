import Foundation
import Network

/// Messages over a connection between two paired devices: each is a four-byte length and then that
/// many bytes. Only public keys and sealed data go over it, so it needs no encryption of its own.
nonisolated public enum PairingChannel {
    public enum Failure: Error { case closed, tooLarge, notReady }

    /// How the Apple TV is found on the network.
    public static let serviceType = "_kodapair._tcp"
    /// More than any library of ours comes to, and less than would let a stranger fill memory.
    static let largest = 48 * 1024 * 1024

    /// Waits until the connection is up.
    public static func connect(_ connection: NWConnection) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let once = Once()
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if once.first() { continuation.resume() }
                case .failed(let error):
                    if once.first() { continuation.resume(throwing: error) }
                case .cancelled:
                    if once.first() { continuation.resume(throwing: Failure.closed) }
                default: break
                }
            }
            connection.start(queue: .global(qos: .userInitiated))
        }
    }

    public static func send(_ message: Data, on connection: NWConnection) async throws {
        guard message.count <= largest else { throw Failure.tooLarge }
        var length = UInt32(message.count).bigEndian
        let framed = Data(bytes: &length, count: 4) + message
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: framed, completion: .contentProcessed { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            })
        }
    }

    /// The next message, refused if it claims to be longer than `limit`.
    public static func receive(on connection: NWConnection, limit: Int? = nil) async throws -> Data {
        let header = try await read(4, on: connection)
        let length = Int(header.withUnsafeBytes { UInt32(bigEndian: $0.loadUnaligned(as: UInt32.self)) })
        guard length <= min(limit ?? largest, largest) else { throw Failure.tooLarge }
        return length == 0 ? Data() : try await read(length, on: connection)
    }

    private static func read(_ count: Int, on connection: NWConnection) async throws -> Data {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
            connection.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, _, error in
                if let error { continuation.resume(throwing: error) }
                else if let data, data.count == count { continuation.resume(returning: data) }
                else { continuation.resume(throwing: Failure.closed) }
            }
        }
    }

    /// Resumes a continuation once, however many times the state handler fires.
    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        func first() -> Bool {
            lock.lock(); defer { lock.unlock() }
            if done { return false }
            done = true
            return true
        }
    }
}

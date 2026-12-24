import CryptoKit
import Foundation

/// Four-digit PINs on profiles, so whoever picks up a shared Apple TV's remote doesn't use someone
/// else's account. Only a salted digest is kept, in the Keychain. It keeps the household out of each
/// other's way; four digits are no defence against someone who can read the Keychain.
nonisolated public struct ProfileLocks: Codable, Equatable, Sendable {
    private struct Lock: Codable, Equatable {
        var salt: Data
        var digest: Data
    }

    public static let length = 4

    private var locks: [UUID: Lock] = [:]

    public init() {}

    public func isLocked(_ id: UUID) -> Bool { locks[id] != nil }

    public mutating func set(_ pin: String, for id: UUID) {
        let salt = SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) }
        locks[id] = Lock(salt: salt, digest: Self.digest(pin, salt))
    }

    public mutating func remove(_ id: UUID) { locks[id] = nil }

    /// Whether `pin` opens the profile; one with no PIN opens to anything.
    public func opens(_ pin: String, for id: UUID) -> Bool {
        guard let lock = locks[id] else { return true }
        return Self.digest(pin, lock.salt) == lock.digest
    }

    private static func digest(_ pin: String, _ salt: Data) -> Data {
        Data(SHA256.hash(data: salt + Data(pin.utf8)))
    }
}

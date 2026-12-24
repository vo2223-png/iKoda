import CryptoKit
import Foundation

/// What an iPhone tells an Apple TV it has paired with: play this video, from here. Each pairing makes
/// one secret key that both keep (in their Keychains), and every command is sealed with it, so only a
/// phone that was paired in person, with the code compared on both screens, can start anything on the TV.
nonisolated public enum TVLink {
    public struct Command: Codable, Sendable, Equatable {
        public var video: Video
        /// Where to start, in seconds; zero is the beginning.
        public var start: TimeInterval
        public var sent: Date
        /// Whether the phone keeps this video out of the watch history (true), or records it
        /// (false); nil leaves it to the Apple TV's own rule.
        public var keptOut: Bool?

        public init(video: Video, start: TimeInterval = 0, keptOut: Bool? = nil, sent: Date = Date()) {
            self.video = video
            self.start = start
            self.keptOut = keptOut
            self.sent = sent
        }
    }

    /// What an iPhone sends an Apple TV it is paired with, now and then, to keep its profiles up to date:
    /// the same bundle pairing makes (without sign-ins or keys), and when it was sealed.
    struct Update: Codable {
        var sent: Date
        var bundle: PairingBundle
        /// When the phone last took what the TV gave back, by the TV's clock; nil if it never has.
        var since: Date?
    }

    /// An update the TV opened: what the phone sent, when the phone last heard back, and the key that opened it,
    /// which the TV seals its reply with.
    public struct UpdateRequest: Sendable {
        public var bundle: PairingBundle
        public var since: Date?
        public var key: Data
    }

    public enum Failure: Error, Equatable { case cannotOpen, stale }

    /// How a listening Apple TV is found on the network.
    public static let serviceType = "_kodasend._tcp"
    /// How a listening Apple TV is found for an update.
    public static let updateServiceType = "_kodasync._tcp"
    /// More than a command ever comes to, and little enough that a stranger can't fill memory.
    public static let largestMessage = 64 * 1024
    /// A command is good for this long, so one overheard on the network can't be played back later.
    static let lifetime: TimeInterval = 60
    /// How many phones one Apple TV remembers.
    static let kept = 8

    /// A new secret for one pairing.
    public static func makeKey() -> Data {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    }

    public static func seal(_ command: Command, key: Data) throws -> Data {
        let plain = try JSONEncoder().encode(command)
        guard let sealed = try AES.GCM.seal(plain, using: cipher(key)).combined else { throw Failure.cannotOpen }
        return sealed
    }

    /// An update for an Apple TV, sealed with a key derived for updates, so a sealed command can never be
    /// taken for one. Only what pairing would carry minus the secrets goes: sign-ins and keys are removed here.
    public static func sealUpdate(_ bundle: PairingBundle, key: Data, since: Date? = nil, now: Date = Date()) throws -> Data {
        var bundle = bundle
        bundle.keys = [:]
        bundle.models = [:]
        bundle.link = nil
        bundle.profiles = bundle.profiles.map { var profile = $0; profile.cookies = nil; return profile }
        let plain = try JSONEncoder().encode(Update(sent: now, bundle: bundle, since: since))
        guard let sealed = try AES.GCM.seal(plain, using: cipher(key, info: updateInfo)).combined else { throw Failure.cannotOpen }
        return sealed
    }

    /// The update, if one of `keys` opens it and it is recent.
    public static func openUpdate(_ sealed: Data, keys: [Data], now: Date = Date()) throws -> PairingBundle {
        try openUpdateRequest(sealed, keys: keys, now: now).bundle
    }

    /// The update with the key that opened it and when the phone last heard back.
    public static func openUpdateRequest(_ sealed: Data, keys: [Data], now: Date = Date()) throws -> UpdateRequest {
        guard let box = try? AES.GCM.SealedBox(combined: sealed) else { throw Failure.cannotOpen }
        for key in keys {
            guard let plain = try? AES.GCM.open(box, using: cipher(key, info: updateInfo)),
                  let update = try? JSONDecoder().decode(Update.self, from: plain) else { continue }
            guard abs(now.timeIntervalSince(update.sent)) <= updateLifetime else { throw Failure.stale }
            return UpdateRequest(bundle: update.bundle, since: update.since, key: key)
        }
        throw Failure.cannotOpen
    }

    /// The command, if one of `keys` opens it and it is recent.
    public static func open(_ sealed: Data, keys: [Data], now: Date = Date()) throws -> Command {
        guard let box = try? AES.GCM.SealedBox(combined: sealed) else { throw Failure.cannotOpen }
        for key in keys {
            guard let plain = try? AES.GCM.open(box, using: cipher(key)),
                  let command = try? JSONDecoder().decode(Command.self, from: plain) else { continue }
            guard abs(now.timeIntervalSince(command.sent)) <= lifetime else { throw Failure.stale }
            return command
        }
        throw Failure.cannotOpen
    }

    /// `keys` with `key` added, newest last; the oldest go first once there are more than an Apple TV keeps.
    public static func adding(_ key: Data, to keys: [Data]) -> [Data] {
        Array((keys.filter { $0 != key } + [key]).suffix(kept))
    }

    /// An update can be big, so it gets longer to arrive than a command.
    static let updateLifetime: TimeInterval = 300
    private static let updateInfo = "koda-update-1"

    static func cipher(_ key: Data, info: String = "koda-send-1") -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: key), salt: Data(), info: Data(info.utf8), outputByteCount: 32)
    }
}

/// An Apple TV an iPhone has paired with: how it is named on the network, and the key they share.
nonisolated public struct PairedAppleTV: Codable, Sendable, Identifiable, Equatable {
    public var name: String
    public var key: Data
    /// The profiles it was given at pairing, which it is kept up to date with. Nil for a pairing made
    /// before updates existed: pair again to start them.
    public var profiles: [UUID]?
    public var id: String { name }

    public init(name: String, key: Data, profiles: [UUID]? = nil) {
        self.name = name
        self.key = key
        self.profiles = profiles
    }
}

public extension PairedAppleTV {
    private static let account = "paired-apple-tvs"

    /// The Apple TVs this device is paired with, from the Keychain.
    static func load() -> [PairedAppleTV] {
        SecretStore.read(account).flatMap { try? JSONDecoder().decode([PairedAppleTV].self, from: $0) } ?? []
    }

    static func save(_ list: [PairedAppleTV]) {
        if let data = try? JSONEncoder().encode(list) { SecretStore.write(data, account: account) }
    }
}

public extension [PairedAppleTV] {
    /// With this Apple TV added, or its key replaced if it was paired before.
    func adding(_ tv: PairedAppleTV) -> [PairedAppleTV] {
        filter { $0.name != tv.name } + [tv]
    }
}

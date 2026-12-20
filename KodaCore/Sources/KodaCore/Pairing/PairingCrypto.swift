import CryptoKit
import Foundation

/// One pairing between two devices on the same network. Each side makes a key pair for this pairing
/// only, they swap the public halves in the clear, and both work out the same secret. From it come a key
/// that seals what is sent, and a six-digit code each screen shows: if the two codes match, nobody sat
/// between them, because a go-between would have made a different secret with each side.
nonisolated public struct PairingCrypto {
    public enum Failure: Error, Equatable { case badKey, cannotOpen }

    private let privateKey = P256.KeyAgreement.PrivateKey()

    public init() {}

    /// What this side sends the other, in the clear.
    public var publicKey: Data { privateKey.publicKey.x963Representation }

    /// The key and the code, from the other side's public key. `initiator` is the side that connected
    /// (the phone): both order the two keys the same way, so both get the same result.
    public func session(with peer: Data, initiator: Bool) throws -> Session {
        guard let theirs = try? P256.KeyAgreement.PublicKey(x963Representation: peer),
              let secret = try? privateKey.sharedSecretFromKeyAgreement(with: theirs) else { throw Failure.badKey }
        let ours = publicKey
        let salt = initiator ? ours + peer : peer + ours
        return Session(secret: secret, salt: salt)
    }

    public struct Session {
        let key: SymmetricKey
        /// Six digits, shown on both screens to be compared.
        public let code: String

        fileprivate init(secret: SharedSecret, salt: Data) {
            key = secret.hkdfDerivedSymmetricKey(using: SHA256.self, salt: salt, sharedInfo: Data("koda-pair-key-1".utf8), outputByteCount: 32)
            let digest = secret.hkdfDerivedSymmetricKey(using: SHA256.self, salt: salt, sharedInfo: Data("koda-pair-code-1".utf8), outputByteCount: 4)
            let number = digest.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
            code = String(format: "%06d", number % 1_000_000)
        }

        public func seal(_ data: Data) throws -> Data {
            try AES.GCM.seal(data, using: key).combined ?? { throw Failure.cannotOpen }()
        }

        public func open(_ data: Data) throws -> Data {
            guard let box = try? AES.GCM.SealedBox(combined: data), let plain = try? AES.GCM.open(box, using: key) else { throw Failure.cannotOpen }
            return plain
        }
    }
}

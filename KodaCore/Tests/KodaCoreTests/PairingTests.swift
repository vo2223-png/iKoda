import Foundation
import Network
import Testing
@testable import KodaCore

@MainActor
@Suite struct PairingTests {
    @Test func bothSidesGetTheSameCodeAndKey() throws {
        let tv = PairingCrypto(), phone = PairingCrypto()
        let a = try tv.session(with: phone.publicKey, initiator: false)
        let b = try phone.session(with: tv.publicKey, initiator: true)
        #expect(a.code == b.code)
        #expect(a.code.count == 6)
        let sealed = try b.seal(Data("hello".utf8))
        #expect(try a.open(sealed) == Data("hello".utf8))
    }

    @Test func aGoBetweenGetsADifferentCodeAndCannotOpenWhatIsSent() throws {
        let tv = PairingCrypto(), phone = PairingCrypto(), mallory = PairingCrypto()
        // Mallory answers the TV as the phone, and the phone as the TV.
        let tvSide = try tv.session(with: mallory.publicKey, initiator: false)
        let phoneSide = try phone.session(with: mallory.publicKey, initiator: true)
        #expect(tvSide.code != phoneSide.code)
        let sealed = try phoneSide.seal(Data("secret".utf8))
        #expect(throws: PairingCrypto.Failure.cannotOpen) { try tvSide.open(sealed) }
    }

    @Test func aBrokenKeyOrMessageIsRefused() throws {
        let one = PairingCrypto(), two = PairingCrypto()
        #expect(throws: PairingCrypto.Failure.badKey) { try one.session(with: Data([1, 2, 3]), initiator: true) }
        let session = try one.session(with: two.publicKey, initiator: true)
        #expect(throws: PairingCrypto.Failure.cannotOpen) { try session.open(Data([9, 9, 9])) }
    }

    @Test func aLibraryIsAddedToAnotherAndNothingIsTakenAway() throws {
        func temp() throws -> URL {
            let url = FileManager.default.temporaryDirectory.appending(path: "koda-pair-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        }
        let phone = Library(directory: try temp()), tv = Library(directory: try temp())
        phone.recordWatch(Video(id: "a", title: "From the phone"))
        phone.saveMoment(Video(id: "a", title: "From the phone"), at: 30, quote: "a passage")
        tv.recordWatch(Video(id: "b", title: "From the TV"))
        let data = try #require(phone.pairingData(device: "iPhone"))
        #expect(tv.merge(pairedData: data))
        #expect(Set(tv.watched.map(\.id)) == ["a", "b"])
        #expect(tv.savedMoments.count == 1)
        // Pairing again changes nothing.
        #expect(tv.merge(pairedData: data))
        #expect(tv.watched.count == 2)
        #expect(tv.savedMoments.count == 1)
        #expect(!tv.merge(pairedData: Data("not a library".utf8)))
    }

    @Test func theNewerSummaryStands() {
        let old = VideoDigest(summary: "old", topic: "A", made: Date(timeIntervalSince1970: 100))
        let new = VideoDigest(summary: "new", topic: "A", made: Date(timeIntervalSince1970: 200))
        let merged = PairingBundle.merging(["x": new, "only-tv": old], with: ["x": old, "only-phone": old])
        #expect(merged["x"]?.summary == "new")
        #expect(merged.count == 3)
    }

    @Test func aBundleSurvivesTheTrip() throws {
        let bundle = PairingBundle(library: Data([1]), digests: ["v": VideoDigest(summary: "s", topic: "t")], keys: [.openAI: "sk-test"], models: [.openAI: "m"])
        let back = try JSONDecoder().decode(PairingBundle.self, from: JSONEncoder().encode(bundle))
        #expect(back.keys[.openAI] == "sk-test")
        #expect(back.models[.openAI] == "m")
        #expect(back.digests["v"]?.topic == "t")
    }

    @Test func messagesCrossARealConnection() async throws {
        let listener = try NWListener(using: .tcp, on: .any)
        let accepted = AsyncStream<NWConnection>.makeStream()
        listener.newConnectionHandler = { accepted.continuation.yield($0) }
        let ready = AsyncStream<UInt16>.makeStream()
        listener.stateUpdateHandler = { if case .ready = $0, let port = listener.port?.rawValue { ready.continuation.yield(port) } }
        listener.start(queue: .global())
        defer { listener.cancel() }
        var port: UInt16 = 0
        for await p in ready.stream { port = p; break }

        let client = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
        try await PairingChannel.connect(client)
        var server: NWConnection?
        for await c in accepted.stream { server = c; break }
        let host = try #require(server)
        try await PairingChannel.connect(host)
        defer { client.cancel(); host.cancel() }

        let big = Data(repeating: 7, count: 300_000)
        try await PairingChannel.send(big, on: client)
        #expect(try await PairingChannel.receive(on: host) == big)
        try await PairingChannel.send(Data("ok".utf8), on: host)
        #expect(try await PairingChannel.receive(on: client) == Data("ok".utf8))
    }
}

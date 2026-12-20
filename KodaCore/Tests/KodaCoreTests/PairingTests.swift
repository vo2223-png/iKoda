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
        let profile = KodaProfile(kind: .youtube, name: "Vul")
        let cookies = YouTubeCookies(cookies: [.init(name: "SID", value: "abc"), .init(name: "SAPISID", value: "def")])
        let bundle = PairingBundle(
            profiles: [PairedProfile(profile: profile, library: Data([1]), digests: ["v": VideoDigest(summary: "s", topic: "t")], cookies: cookies),
                       PairedProfile(profile: KodaProfile(kind: .device, name: "Guest"), library: Data([2]), digests: [:])],
            keys: [.openAI: "sk-test"], models: [.openAI: "m"])
        let back = try JSONDecoder().decode(PairingBundle.self, from: JSONEncoder().encode(bundle))
        #expect(back.format == 2)
        #expect(back.keys[.openAI] == "sk-test")
        #expect(back.models[.openAI] == "m")
        #expect(back.profiles.count == 2)
        #expect(back.profiles[0].profile.id == profile.id)
        #expect(back.profiles[0].digests["v"]?.topic == "t")
        #expect(back.profiles[0].cookies == cookies)
        #expect(back.profiles[1].cookies == nil)
    }

    @Test func aSignInIsTheTVsOnlyWhenItCameWithTheProfile() {
        var phone = KodaProfile(kind: .youtube, name: "Vul")
        phone.handle = "@vul"
        phone.datasyncId = "123"
        phone.accountPhoto = URL(string: "https://example.com/a.jpg")
        phone.picture = .photo
        // Sent with its cookies: an account on the TV.
        let withCookies = PairingBundle.incoming(PairedProfile(profile: phone, library: Data(), digests: [:], cookies: YouTubeCookies(cookies: [.init(name: "SID", value: "x")])), existing: nil)
        #expect(withCookies.isSignedIn)
        #expect(withCookies.handle == "@vul")
        #expect(withCookies.picture == .drawn || withCookies.picture == .account)
        // Sent without: only the library, nothing that looks signed in.
        let without = PairingBundle.incoming(PairedProfile(profile: phone, library: Data(), digests: [:]), existing: nil)
        #expect(!without.isSignedIn)
        #expect(without.handle == nil && without.datasyncId == nil && without.accountPhoto == nil)
        // A TV that already holds the sign-in keeps it when the phone sends the library alone.
        var held = phone
        held.isExpired = true
        let kept = PairingBundle.incoming(PairedProfile(profile: phone, library: Data(), digests: [:]), existing: held)
        #expect(kept.isSignedIn)
        #expect(kept.isExpired)
    }

    @Test func aPairedProfileJoinsTheRosterAndIsUpdatedNotDuplicated() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "koda-roster-\(UUID().uuidString)")
        let roster = ProfileRoster(root: root)
        var guest = KodaProfile(kind: .device, name: "Guest")
        roster.adopt(guest)
        #expect(roster.profiles.count == 2)
        guest.name = "Guest Two"
        roster.adopt(guest)
        #expect(roster.profiles.count == 2)
        #expect(roster.profile(guest.id)?.name == "Guest Two")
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

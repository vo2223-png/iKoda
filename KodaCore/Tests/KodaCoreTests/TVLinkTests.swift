import Foundation
import Testing
@testable import KodaCore

@Suite struct TVLinkTests {
    private let video = Video(id: "abc123", title: "A talk", channel: ChannelRef(id: "UC1", name: "Channel"))

    @Test func theTVOpensWhatThePhoneSealed() throws {
        let key = TVLink.makeKey()
        let sealed = try TVLink.seal(.init(video: video, start: 754), key: key)
        let command = try TVLink.open(sealed, keys: [key])
        #expect(command.video == video)
        #expect(command.start == 754)
    }

    @Test func aStrangersKeyOpensNothing() throws {
        let sealed = try TVLink.seal(.init(video: video), key: TVLink.makeKey())
        #expect(throws: TVLink.Failure.cannotOpen) { try TVLink.open(sealed, keys: [TVLink.makeKey()]) }
        #expect(throws: TVLink.Failure.cannotOpen) { try TVLink.open(sealed, keys: []) }
        #expect(throws: TVLink.Failure.cannotOpen) { try TVLink.open(Data("not sealed".utf8), keys: [TVLink.makeKey()]) }
    }

    @Test func anUpdateCarriesProfilesButNeverSignInsKeysOrTheLink() throws {
        let key = TVLink.makeKey()
        let cookies = YouTubeCookies(cookies: [.init(name: "SID", value: "abc")])
        let profile = KodaProfile(kind: .youtube, name: "Vul")
        let bundle = PairingBundle(profiles: [PairedProfile(profile: profile, library: Data([1, 2]), digests: [:], cookies: cookies)],
                                   keys: [.openAI: "sk-secret"], models: [.openAI: "gpt"], link: TVLink.makeKey())
        let opened = try TVLink.openUpdate(try TVLink.sealUpdate(bundle, key: key), keys: [key])
        #expect(opened.profiles.map(\.profile.id) == [profile.id])
        #expect(opened.profiles.first?.library == Data([1, 2]))
        #expect(opened.profiles.first?.cookies == nil)
        #expect(opened.keys.isEmpty && opened.models.isEmpty && opened.link == nil)
    }

    @Test func anUpdateAndACommandCannotBeTakenForEachOther() throws {
        let key = TVLink.makeKey()
        let update = try TVLink.sealUpdate(PairingBundle(profiles: [], keys: [:], models: [:]), key: key)
        let command = try TVLink.seal(.init(video: video), key: key)
        #expect(throws: TVLink.Failure.cannotOpen) { try TVLink.open(update, keys: [key]) }
        #expect(throws: TVLink.Failure.cannotOpen) { try TVLink.openUpdate(command, keys: [key]) }
        #expect(throws: TVLink.Failure.cannotOpen) { try TVLink.openUpdate(update, keys: [TVLink.makeKey()]) }
    }

    @Test func anOldUpdateIsRefused() throws {
        let key = TVLink.makeKey()
        let sealed = try TVLink.sealUpdate(PairingBundle(profiles: [], keys: [:], models: [:]), key: key, now: Date(timeIntervalSinceNow: -900))
        #expect(throws: TVLink.Failure.stale) { try TVLink.openUpdate(sealed, keys: [key]) }
    }

    @Test func aPairingMadeBeforeUpdatesStillLoadsWithoutProfiles() throws {
        let old = Data(#"{"name":"Living room","key":"AAAA"}"#.utf8)
        let tv = try JSONDecoder().decode(PairedAppleTV.self, from: old)
        #expect(tv.name == "Living room" && tv.profiles == nil)
    }

    @Test func anyPairedPhoneIsRecognised() throws {
        let first = TVLink.makeKey(), second = TVLink.makeKey()
        let sealed = try TVLink.seal(.init(video: video), key: second)
        #expect(try TVLink.open(sealed, keys: [first, second]).video == video)
    }

    @Test func anOldCommandIsRefused() throws {
        let key = TVLink.makeKey()
        let sent = Date(timeIntervalSince1970: 1_000_000)
        let sealed = try TVLink.seal(.init(video: video, sent: sent), key: key)
        #expect(try TVLink.open(sealed, keys: [key], now: sent.addingTimeInterval(30)).video == video)
        #expect(throws: TVLink.Failure.stale) { try TVLink.open(sealed, keys: [key], now: sent.addingTimeInterval(120)) }
        #expect(throws: TVLink.Failure.stale) { try TVLink.open(sealed, keys: [key], now: sent.addingTimeInterval(-120)) }
    }

    @Test func aTVKeepsTheNewestPhonesOnly() {
        var keys: [Data] = []
        let made = (0..<10).map { _ in TVLink.makeKey() }
        for key in made { keys = TVLink.adding(key, to: keys) }
        #expect(keys == Array(made.suffix(8)))
        #expect(TVLink.adding(made[9], to: keys).count == 8)
    }

    @Test func pairingAgainReplacesTheTVsKey() {
        let old = PairedAppleTV(name: "Living room", key: TVLink.makeKey())
        let other = PairedAppleTV(name: "Bedroom", key: TVLink.makeKey())
        let fresh = PairedAppleTV(name: "Living room", key: TVLink.makeKey())
        let list = [old, other].adding(fresh)
        #expect(list.count == 2)
        #expect(list.first { $0.name == "Living room" }?.key == fresh.key)
    }

    @Test func aPairingBundleCarriesTheLink() throws {
        let key = TVLink.makeKey()
        let bundle = PairingBundle(profiles: [], keys: [:], models: [:], link: key)
        let back = try JSONDecoder().decode(PairingBundle.self, from: JSONEncoder().encode(bundle))
        #expect(back.link == key)
        // A bundle from before this existed has none.
        let old = try JSONSerialization.data(withJSONObject: ["format": 2, "profiles": [], "keys": [], "models": []])
        #expect(try JSONDecoder().decode(PairingBundle.self, from: old).link == nil)
    }
}

@Suite struct TopShelfFeedTests {
    @Test func theFeedSurvivesTheRoundTrip() throws {
        let item = TopShelfFeed.Item(id: "abc", title: "A talk", channel: "Channel", image: URL(string: "https://i.ytimg.com/vi/abc/hq720.jpg")!, start: 300, fraction: 0.4)
        let feed = TopShelfFeed(items: [item])
        #expect(try JSONDecoder().decode(TopShelfFeed.self, from: JSONEncoder().encode(feed)) == feed)
    }

    @Test func aCardsLinkNamesTheVideoAndWhereItWasLeft() throws {
        let url = TopShelfFeed.link(videoID: "dQw4w9WgXcQ", start: 754.9)
        #expect(url.absoluteString == "kodatv://play?v=dQw4w9WgXcQ&t=754")
        let parsed = try #require(TopShelfFeed.parse(url))
        #expect(parsed.videoID == "dQw4w9WgXcQ")
        #expect(parsed.start == 754)
    }

    @Test func otherLinksAreNotPlayLinks() {
        #expect(TopShelfFeed.parse(URL(string: "https://youtube.com/watch?v=abc")!) == nil)
        #expect(TopShelfFeed.parse(URL(string: "kodatv://play?t=5")!) == nil)
        #expect(TopShelfFeed.parse(URL(string: "kodatv://settings?v=abc")!) == nil)
        #expect(TopShelfFeed.parse(URL(string: "kodatv://play?v=abc")!)?.start == 0)
    }
}

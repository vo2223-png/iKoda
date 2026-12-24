import Foundation
import Testing
@testable import KodaCore

struct TVRemoteTests {
    @Test func onlyThePairedPhoneIsObeyedAndOnlyWhileFresh() throws {
        let key = TVLink.makeKey(), now = Date()
        let action = TVLink.RemoteAction.enqueue(Video(id: "abc", title: "A"))
        let sealed = try TVLink.sealRemote(action, key: key, now: now)
        let opened = try TVLink.openRemote(sealed, keys: [TVLink.makeKey(), key], now: now)
        #expect(opened.action == action && opened.key == key)
        #expect(throws: TVLink.Failure.cannotOpen) { try TVLink.openRemote(sealed, keys: [TVLink.makeKey()], now: now) }
        #expect(throws: TVLink.Failure.stale) { try TVLink.openRemote(sealed, keys: [key], now: now + 120) }
        // A remote's message can't pass for "play this video".
        #expect(throws: TVLink.Failure.cannotOpen) { try TVLink.open(sealed, keys: [key]) }
    }

    @Test func theAnswerComesBackSealed() throws {
        let key = TVLink.makeKey()
        let status = TVLink.RemoteStatus(playing: Video(id: "abc", title: "A"), time: 12, duration: 60, isPlaying: true, queue: [Video(id: "def", title: "B")])
        #expect(try TVLink.openStatus(TVLink.sealStatus(status, key: key), key: key) == status)
    }
}

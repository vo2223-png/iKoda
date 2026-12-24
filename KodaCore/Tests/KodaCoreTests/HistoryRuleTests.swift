import Foundation
import Testing
@testable import KodaCore

struct HistoryRuleTests {
    @Test func aCommandKeepsTheChoiceAndReadsOneWithout() throws {
        let key = TVLink.makeKey()
        let video = Video(id: "a", title: "A")
        let kept = try TVLink.open(TVLink.seal(.init(video: video, keptOut: true), key: key), keys: [key])
        #expect(kept.keptOut == true)
        let unsaid = try TVLink.open(TVLink.seal(.init(video: video), key: key), keys: [key])
        #expect(unsaid.keptOut == nil)
    }

    @Test func recordsWhenItCannotTell() {
        #expect(HistoryRule.records(Video(id: "a", title: "A"), subscribed: [], watched: []))
    }

    @Test func keepsOutOnlyNewVideosFromOtherChannels() {
        let mine = [ChannelRef(id: "UC1", name: "Mine")]
        let subscribed = Video(id: "a", title: "A", channel: ChannelRef(id: "UC1", name: "Mine"))
        let other = Video(id: "b", title: "B", channel: ChannelRef(id: "UC2", name: "Other"))
        #expect(HistoryRule.records(subscribed, subscribed: mine, watched: []))
        #expect(!HistoryRule.records(other, subscribed: mine, watched: []))
        #expect(HistoryRule.records(other, subscribed: mine, watched: [other]))
    }
}

import Foundation
import Testing
@testable import KodaCore

struct SponsorSkipsTests {
    private func segment(_ id: String, _ category: SponsorSegment.Category, _ start: TimeInterval, _ end: TimeInterval) -> SponsorSegment {
        SponsorSegment(id: id, category: category, start: start, end: end)
    }

    @Test func aPartIsLeftOnceThenPlays() {
        var skips = SponsorSkips([segment("a", .sponsor, 10, 40)])
        #expect(skips.leave(at: 9.9) == nil)
        #expect(skips.leave(at: 10)?.end == 40)
        // The viewer went back to it.
        #expect(skips.leave(at: 12) == nil)
    }

    @Test func introsPlayAndAnEndingPartIsNotWorthAJump() {
        var skips = SponsorSkips([segment("i", .intro, 0, 15), segment("a", .selfpromo, 20, 30)])
        #expect(skips.leave(at: 1) == nil)
        #expect(skips.leave(at: 29.6) == nil)
        #expect(skips.leave(at: 25)?.id == "a")
    }

    @Test func aPartChosenOnPurposePlaysAndTheNextIsStillLeft() {
        var skips = SponsorSkips([segment("a", .sponsor, 10, 40), segment("b", .interaction, 60, 70)])
        skips.allow(at: 20)
        #expect(skips.leave(at: 20) == nil)
        #expect(skips.leave(at: 61)?.id == "b")
    }
}

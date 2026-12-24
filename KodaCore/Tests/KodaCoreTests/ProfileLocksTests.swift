import Foundation
import Testing
@testable import KodaCore

struct ProfileLocksTests {
    @Test func onlyThePinOpensALockedProfile() throws {
        let locked = UUID(), open = UUID()
        var locks = ProfileLocks()
        locks.set("0412", for: locked)
        #expect(locks.isLocked(locked) && !locks.isLocked(open))
        #expect(locks.opens("0412", for: locked))
        #expect(!locks.opens("0413", for: locked))
        #expect(locks.opens("", for: open))
        let restored = try JSONDecoder().decode(ProfileLocks.self, from: JSONEncoder().encode(locks))
        #expect(restored.opens("0412", for: locked))
        locks.remove(locked)
        #expect(!locks.isLocked(locked))
    }

    @Test func videosAreDealtOneFromEachList() {
        let video = { Video(id: $0, title: $0) }
        let dealt = Video.dealt([[video("a1"), video("a2")], [video("b1"), video("a1"), video("b3")], []])
        #expect(dealt.map(\.id) == ["a1", "b1", "a2", "b3"])
    }
}

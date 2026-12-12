import Foundation
import Testing
@testable import KodaCore

@MainActor
struct NewVideosTests {
    @Test func nothingIsNewBeforeTheFirstVisit() {
        #expect(Library.newVideoIDs(in: ["a", "b"], since: nil).isEmpty)
    }

    @Test func newIsWhatTheFeedDidNotHold() {
        #expect(Library.newVideoIDs(in: ["c", "b", "a"], since: ["a", "b"]) == ["c"])
        #expect(Library.newVideoIDs(in: [], since: ["a"]).isEmpty)
    }

    @Test func markingKeepsOlderOnesAndTheNewestFirst() {
        let library = Library(directory: nil)
        library.markSubscriptionsSeen(["a", "b"])
        library.markSubscriptionsSeen(["c", "a"])
        #expect(library.subscriptionsSeen == ["c", "a", "b"])
    }

    @Test func theSeenListIsCapped() {
        let library = Library(directory: nil)
        library.markSubscriptionsSeen((0..<(Library.subscriptionsSeenLimit + 50)).map(String.init))
        #expect(library.subscriptionsSeen?.count == Library.subscriptionsSeenLimit)
        #expect(library.subscriptionsSeen?.first == "0")
    }

    @Test func survivesRestartAndClearingHistory() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = Library(directory: directory)
        library.markSubscriptionsSeen(["a", "b"])
        library.clearHistory()
        library.flush(force: true)
        #expect(Library(directory: directory).subscriptionsSeen == ["a", "b"])
    }
}

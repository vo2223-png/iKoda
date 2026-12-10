import Foundation
import Testing
@testable import KodaCore

@MainActor
@Suite struct SavedMomentTests {
    private let video = Video(id: "abc", title: "Europe: Part One", channel: ChannelRef(id: "UC1", name: "Middle Nation"))
    private let other = Video(id: "xyz", title: "Money")

    @Test func savesOnceAroundTheSameSecond() {
        let library = Library(directory: nil)
        library.saveMoment(video, at: 811, quote: "Their money came from the east")
        library.saveMoment(video, at: 812.5, quote: "Same place")
        library.saveMoment(video, at: 900, quote: "Elsewhere")
        #expect(library.savedMoments.map(\.start) == [900, 811])
        #expect(library.isSaved("abc", at: 810))
        #expect(!library.isSaved("xyz", at: 810))
    }

    @Test func removesByIdOrByPlace() {
        let library = Library(directory: nil)
        library.saveMoment(video, at: 10, quote: "a")
        library.saveMoment(video, at: 100, quote: "b")
        library.removeMoment("abc", at: 10)
        #expect(library.savedMoments.map(\.quote) == ["b"])
        library.removeMoment(library.savedMoments[0].id)
        #expect(library.savedMoments.isEmpty)
    }

    @Test func noteIsTrimmedAndKept() {
        let library = Library(directory: nil)
        library.saveMoment(video, at: 10, quote: "a")
        library.setNote("  where wealth came from \n", for: library.savedMoments[0].id)
        #expect(library.savedMoments[0].note == "where wealth came from")
    }

    @Test func survivesRestartAndClearingHistory() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = Library(directory: directory)
        library.saveMoment(video, at: 811, quote: "kept")
        library.clearHistory()
        library.flush(force: true)
        let reopened = Library(directory: directory)
        #expect(reopened.savedMoments.map(\.quote) == ["kept"])
        #expect(reopened.savedMoments[0].video.title == "Europe: Part One")
    }

    @Test func markdownGroupsByVideoWithTimestampLinks() {
        let first = SavedMoment(video: video, start: 3725, quote: "later", saved: Date(timeIntervalSince1970: 1))
        let second = SavedMoment(video: video, start: 65, quote: "earlier", note: "my note", saved: Date(timeIntervalSince1970: 2))
        let third = SavedMoment(video: other, start: 5, quote: "other", saved: Date(timeIntervalSince1970: 3))
        let text = SavedMoment.markdown([third, second, first])
        #expect(text == """
        # Saved Moments

        ## [Europe: Part One](https://youtu.be/abc)
        *Middle Nation*

        - [1:05](https://youtu.be/abc?t=65) earlier
          - Note: my note

        - [1:02:05](https://youtu.be/abc?t=3725) later

        ## [Money](https://youtu.be/xyz)

        - [0:05](https://youtu.be/xyz?t=5) other

        """)
    }
}

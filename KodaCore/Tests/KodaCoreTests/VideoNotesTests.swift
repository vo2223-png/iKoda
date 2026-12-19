import Foundation
import Testing
@testable import KodaCore

@Suite struct VideoNotesTests {
    private let video = Video(id: "abc", title: "Europe: Part One ", channel: ChannelRef(id: "UC1", name: "Middle Nation"))

    @Test func aVideoWithEverythingGetsEverySection() {
        let chapters = [VideoChapter(title: "Intro", start: 0), VideoChapter(title: "The coast", start: 754)]
        let lines = ChapterSummaries(starts: [0, 754], lines: ["Sets the scene.", ""])
        let moment = SavedMoment(video: video, start: 154, quote: "Money moved to the coast.", note: "Check this")
        let text = VideoNotes.markdown(video, digest: VideoDigest(summary: "How Europe's geography shaped it.", topic: "History"),
                                       chapters: chapters, chapterLines: lines, moments: [moment])
        #expect(text.hasPrefix("# Europe: Part One\n"))
        #expect(text.contains("*Middle Nation* · [Watch on YouTube](https://youtu.be/abc)"))
        #expect(text.contains("How Europe's geography shaped it."))
        #expect(text.contains("Topic: History"))
        #expect(text.contains("- [0:00](https://youtu.be/abc?t=0) Intro — Sets the scene."))
        #expect(text.contains("- [12:34](https://youtu.be/abc?t=754) The coast\n"))
        #expect(text.contains("- [2:34](https://youtu.be/abc?t=154) Money moved to the coast.\n  - Note: Check this"))
    }

    @Test func sectionsWithNothingInThemAreLeftOut() {
        let text = VideoNotes.markdown(video, digest: nil)
        #expect(!text.contains("Chapters"))
        #expect(!text.contains("Saved Moments"))
        #expect(!VideoNotes.hasNotes(digest: nil, chapterLines: nil, moments: []))
        #expect(!VideoNotes.hasNotes(digest: VideoDigest(summary: "", topic: "Music"), chapterLines: nil, moments: []))
        #expect(VideoNotes.hasNotes(digest: VideoDigest(summary: "Something.", topic: "Other"), chapterLines: nil, moments: []))
    }

    @Test func chapterLinesFromOtherChaptersAreNotUsed() {
        let chapters = [VideoChapter(title: "Intro", start: 0)]
        let stale = ChapterSummaries(starts: [0, 99], lines: ["Old.", "Older."])
        #expect(!VideoNotes.markdown(video, digest: nil, chapters: chapters, chapterLines: stale).contains("Old."))
    }

    @Test func aTopicListsEachVideoWithItsSummaryAndMoments() {
        let other = Video(id: "def", title: "")
        let text = VideoNotes.markdown(topic: "History", entries: [
            (video, VideoDigest(summary: "About Europe.", topic: "History"),
             [SavedMoment(video: video, start: 3700, quote: "Late line.")]),
            (other, nil, []),
        ])
        #expect(text.hasPrefix("# History\n"))
        #expect(text.contains("## [Europe: Part One](https://youtu.be/abc)"))
        #expect(text.contains("- [1:01:40](https://youtu.be/abc?t=3700) Late line."))
        #expect(text.contains("## [Untitled Video](https://youtu.be/def)"))
    }

    @Test func relatedVideosExcludeTheOneBeingWatched() {
        let directory = FileManager.default.temporaryDirectory.appending(path: "koda-related-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        func save(_ id: String, _ lines: [String]) {
            TranscriptIndex.save(IndexedTranscript(video: Video(id: id, title: id),
                                                   passages: lines.enumerated().map { .init(start: Double($0.offset) * 10, text: $0.element) }),
                                 in: directory)
        }
        save("self", ["Medieval trade routes and merchants", "Merchants moved money to coastal cities", "Trade routes again"])
        save("near", ["How merchants financed trade routes"])
        save("far", ["A recipe for sourdough bread"])
        let related = TranscriptIndex.related(to: "self", about: "Medieval merchants and trade routes", in: directory)
        #expect(related.map(\.video.id) == ["near"])
    }

    @Test func keyPointsAreLinksToWhereTheyAreMade() {
        let video = Video(id: "abc", title: "Europe")
        let digest = VideoDigest(summary: "Rivers shaped Europe.", topic: "History",
                                 points: [.init(start: 75, text: "Rivers made trade easy."), .init(start: 3725, text: "Borders followed.")])
        let text = VideoNotes.markdown(video, digest: digest)
        #expect(text.contains("## Key Points"))
        #expect(text.contains("- [1:15](https://youtu.be/abc?t=75) Rivers made trade easy."))
        #expect(text.contains("- [1:02:05](https://youtu.be/abc?t=3725) Borders followed."))
    }
}

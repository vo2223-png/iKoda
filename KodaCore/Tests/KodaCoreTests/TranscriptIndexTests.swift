import Foundation
import Testing
@testable import KodaCore

@Suite struct TranscriptIndexTests {
    private func folder() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "koda-index-\(UUID().uuidString)")
    }

    private func transcript(_ id: String, _ lines: [String], added: Date = Date()) -> IndexedTranscript {
        IndexedTranscript(video: Video(id: id, title: "Video \(id)"), added: added,
                          passages: lines.enumerated().map { .init(start: Double($0.offset) * 10, text: $0.element) })
    }

    @Test func findsPassagesWithEveryWordFoldingCaseAndAccents() {
        let directory = folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        TranscriptIndex.save(transcript("aaa", ["The café menu changed", "Nothing here"]), in: directory)
        TranscriptIndex.save(transcript("bbb", ["Menu prices went up"]), in: directory)
        let hits = TranscriptIndex.search("CAFE menu", in: directory)
        #expect(hits.map(\.video.id) == ["aaa"])
        #expect(hits.first?.passages.first?.start == 0)
    }

    @Test func moreMatchingPassagesRankFirst() {
        let directory = folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        TranscriptIndex.save(transcript("one", ["pricing once"]), in: directory)
        TranscriptIndex.save(transcript("two", ["pricing here", "and pricing there", "pricing again", "pricing more"]), in: directory)
        let hits = TranscriptIndex.search("pricing", in: directory)
        #expect(hits.map(\.video.id) == ["two", "one"])
        #expect(hits[0].count == 4)
        #expect(hits[0].passages.count == TranscriptIndex.passagesPerVideo)
    }

    @Test func removeAndClearForgetVideos() {
        let directory = folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        TranscriptIndex.save(transcript("aaa", ["hello world"]), in: directory)
        TranscriptIndex.save(transcript("bbb", ["hello again"]), in: directory)
        TranscriptIndex.remove("aaa", in: directory)
        #expect(TranscriptIndex.search("hello", in: directory).map(\.video.id) == ["bbb"])
        TranscriptIndex.clear(in: directory)
        #expect(TranscriptIndex.search("hello", in: directory).isEmpty)
    }

    @Test func aFileIsNeverNamedFromAnUnsafeId() {
        let directory = folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        TranscriptIndex.save(transcript("../escape", ["hello"]), in: directory)
        #expect(TranscriptIndex.search("hello", in: directory).isEmpty)
    }

    @Test func aVideoWithNoCaptionsIsKnownButNeverFound() {
        let directory = folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        TranscriptIndex.save(transcript("quiet", []), in: directory)
        TranscriptIndex.save(transcript("talky", ["hello"]), in: directory)
        #expect(TranscriptIndex.indexedIds(in: directory) == ["quiet", "talky"])
        #expect(TranscriptIndex.search("hello", in: directory).map(\.video.id) == ["talky"])
    }
}

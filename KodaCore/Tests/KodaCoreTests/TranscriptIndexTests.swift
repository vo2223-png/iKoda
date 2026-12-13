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

    @Test func aKeptVideoCanBeLookedUpById() {
        let directory = folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        TranscriptIndex.save(transcript("aaa", ["Hello there"]), in: directory)
        #expect(TranscriptIndex.video("aaa", in: directory)?.title == "Video aaa")
        #expect(TranscriptIndex.video("zzz", in: directory) == nil)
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

    @Test func aWordMatchesByItsBeginning() {
        let directory = folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        TranscriptIndex.save(transcript("aaa", ["We keep investing in people"]), in: directory)
        #expect(TranscriptIndex.search("invest", in: directory).map(\.video.id) == ["aaa"])
        #expect(TranscriptIndex.search("vesting", in: directory).isEmpty)
    }

    @Test func savingAVideoAgainReplacesItsPassages() {
        let directory = folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        TranscriptIndex.save(transcript("aaa", ["old words"]), in: directory)
        TranscriptIndex.save(transcript("aaa", ["new words"]), in: directory)
        #expect(TranscriptIndex.search("old", in: directory).isEmpty)
        #expect(TranscriptIndex.search("new", in: directory).count == 1)
    }

    @Test func theOldestVideosGoPastTheLimit() {
        let directory = folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let now = Date()
        for index in 0..<(TranscriptIndex.limit + 2) {
            TranscriptIndex.save(transcript("v\(index)", ["shared words"], added: now.addingTimeInterval(Double(index))), in: directory)
        }
        let ids = TranscriptIndex.indexedIds(in: directory)
        #expect(ids.count == TranscriptIndex.limit)
        #expect(!ids.contains("v0") && ids.contains("v\(TranscriptIndex.limit + 1)"))
    }

    @Test func aFolderOfFilesFromAnEarlierVersionMovesIn() throws {
        let directory = folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let legacy = directory.appending(path: "Transcripts", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        try JSONEncoder().encode(transcript("old", ["from the folder"])).write(to: legacy.appending(path: "old.json"))
        #expect(TranscriptIndex.search("folder", in: directory).map(\.video.id) == ["old"])
        #expect(!FileManager.default.fileExists(atPath: legacy.path))
    }

    @Test func aQuestionFindsItsPassagesAcrossVideos() {
        let directory = folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        TranscriptIndex.save(transcript("aaa", ["our pricing strategy changed", "unrelated talk"]), in: directory)
        TranscriptIndex.save(transcript("bbb", ["prices went up after the launch"]), in: directory)
        TranscriptIndex.save(transcript("ccc", ["cooking pasta tonight"]), in: directory)
        let excerpts = TranscriptIndex.excerpts(for: "What did anyone say about pricing strategy?", in: directory)
        #expect(excerpts.first?.video.id == "aaa")
        #expect(!excerpts.contains { $0.video.id == "ccc" })
    }

    @Test func aQuestionsFillerWordsAreLeftOut() {
        #expect(TranscriptIndex.significantWords("What did he say about the Pricing Strategy?") == ["pricing", "strategy"])
    }
}

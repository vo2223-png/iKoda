import Foundation
import Testing
@testable import KodaCore

@Suite struct CommentInsightStoreTests {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func insightsAreKeptPerVideoAndReplacedOnRefresh() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(CommentInsightStore.load("a", in: dir) == nil)
        CommentInsightStore.save("first", for: "a", in: dir)
        CommentInsightStore.save("other", for: "b", in: dir)
        #expect(CommentInsightStore.load("a", in: dir) == "first")
        CommentInsightStore.save("second", for: "a", in: dir)
        #expect(CommentInsightStore.load("a", in: dir) == "second")
        #expect(CommentInsightStore.load("b", in: dir) == "other")
    }

    @Test func aDamagedFileReadsAsNothingInsteadOfCrashing() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data("not json".utf8).write(to: dir.appending(path: "CommentInsights.json"))
        #expect(CommentInsightStore.load("a", in: dir) == nil)
    }
}

@MainActor @Suite struct KeptAIWritingTests {
    @Test func clearingHistoryKeepsWhatTheAIWrote() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let library = Library(directory: dir)
        CommentInsightStore.save("insight", for: "v", in: dir)
        VideoDigestStore.save(["v": VideoDigest(summary: "s", topic: "Education")], in: dir)
        ChapterSummaryStore.save(["v": ChapterSummaries(starts: [0], lines: ["l"])], in: dir)
        library.clearHistory()
        #expect(CommentInsightStore.load("v", in: dir) == "insight")
        #expect(VideoDigestStore.load(in: dir)["v"]?.summary == "s")
        #expect(ChapterSummaryStore.load(in: dir)["v"]?.lines == ["l"])
    }
}

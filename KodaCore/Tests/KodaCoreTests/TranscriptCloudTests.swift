import Foundation
import Testing
@testable import KodaCore

/// What an Apple TV needs of the transcripts the other devices read: the file CloudKit carries is the one
/// `TranscriptShare` makes, taken into the index, and read back as a transcript without asking YouTube.
@Suite struct TranscriptCloudTests {
    private func temp() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func indexed(_ id: String, _ words: String...) -> IndexedTranscript {
        IndexedTranscript(video: Video(id: id, title: "Video \(id)"), passages: words.enumerated().map { .init(start: Double($0.offset) * 10, text: $0.element) })
    }

    @Test func aSharedFileIsTakenIntoTheIndexAndNothingElse() throws {
        let folder = try temp(), phone = try temp(), tv = try temp()
        TranscriptIndex.save(indexed("aaaaaaaaaaa", "hello there", "second passage"), in: phone)
        TranscriptShare.export(from: phone, to: folder, device: "phone")
        let files = TranscriptShare.ownFiles(in: folder, device: "phone")
        #expect(files.keys.sorted() == ["aaaaaaaaaaa"])

        let data = try #require(try? Data(contentsOf: files["aaaaaaaaaaa"]!))
        // A file under another video's name is refused, and so is rubbish.
        #expect(!TranscriptShare.take(data, expecting: "bbbbbbbbbbb", into: tv))
        #expect(!TranscriptShare.take(Data("not a transcript".utf8), expecting: "aaaaaaaaaaa", into: tv))
        #expect(TranscriptIndex.indexedIds(in: tv).isEmpty)

        #expect(TranscriptShare.take(data, expecting: "aaaaaaaaaaa", into: tv))
        #expect(TranscriptIndex.passages(of: "aaaaaaaaaaa", in: tv)?.map(\.text) == ["hello there", "second passage"])
    }

    @Test func aDeviceOnlyListsItsOwnFiles() throws {
        let folder = try temp(), phone = try temp(), pad = try temp()
        TranscriptIndex.save(indexed("aaaaaaaaaaa", "one"), in: phone)
        TranscriptIndex.save(indexed("bbbbbbbbbbb", "two"), in: pad)
        TranscriptShare.export(from: phone, to: folder, device: "phone")
        TranscriptShare.export(from: pad, to: folder, device: "pad")
        #expect(TranscriptShare.ownFiles(in: folder, device: "phone").keys.sorted() == ["aaaaaaaaaaa"])
        #expect(TranscriptShare.ownFiles(in: folder, device: "tv-1").isEmpty)
    }

    @Test func keptPassagesReadAsATranscript() throws {
        let kept: [IndexedTranscript.Passage] = [.init(start: 30, text: "second passage here"), .init(start: 0, text: "hello  there"), .init(start: 12, text: "")]
        let transcript = try #require(Transcript(kept: kept))
        // In order, empty ones left out, each lasting until the next begins.
        #expect(transcript.paragraphs.map(\.text) == ["hello there", "second passage here"])
        #expect(transcript.paragraphs.map(\.start) == [0, 30])
        #expect(transcript.paragraphs[0].end == 30)
        #expect(transcript.paragraphs[1].end > 30)
        #expect(!transcript.isWordTimed)
        #expect(transcript.paragraphIndex(at: 31) == 1)
        #expect(transcript.clipped(around: 5, before: 10, after: 10).paragraphs.map(\.text) == ["hello there"])
        // A video without captions has nothing to read.
        #expect(Transcript(kept: []) == nil)
        #expect(Transcript(kept: [.init(start: 0, text: "")]) == nil)
    }

    @Test func whatADeviceRemembersIsKeptBesideItsIndex() throws {
        let directory = try temp()
        #expect(TranscriptCloud.sent(in: directory).isEmpty)
        #expect(TranscriptCloud.token(in: directory) == nil)
        TranscriptCloud.setSent(["b", "a"], in: directory)
        TranscriptCloud.setToken(Data([1, 2, 3]), in: directory)
        #expect(TranscriptCloud.sent(in: directory) == ["a", "b"])
        #expect(TranscriptCloud.token(in: directory) == Data([1, 2, 3]))
        TranscriptCloud.setToken(nil, in: directory)
        #expect(TranscriptCloud.token(in: directory) == nil)
    }
}

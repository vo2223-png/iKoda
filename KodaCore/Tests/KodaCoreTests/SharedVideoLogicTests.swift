import Foundation
import Testing
@testable import KodaCore

@Suite struct SharedVideoLogicTests {
    private func transcript(_ texts: [String]) -> Transcript {
        let passages = texts.enumerated().map { IndexedTranscript.Passage(start: Double($0.offset) * 10, text: $0.element) }
        return Transcript(kept: passages)!
    }

    @Test func aTranslationKeepsPassagesAndTimes() throws {
        let original = transcript(["hallo welt", "wie geht es"])
        let result = try #require(original.translated(with: [0: "hello world"]))
        #expect(result.paragraphs.map(\.text) == ["hello world", "wie geht es"])
        #expect(result.paragraphs.map(\.start) == original.paragraphs.map(\.start))
        #expect(original.translated(with: [:]) == nil)
    }

    @Test func translationStartsAtThePassageBeingSpoken() {
        let batches = transcript(["a a", "b b", "c c", "d d", "e e"]).translationBatches(from: 2, words: 4)
        #expect(batches.map { $0.map(\.id) } == [[2, 3], [4], [0, 1]])
        #expect(transcript(["a b c d e f"]).translationBatches(words: 2).map(\.count) == [1])
    }

    @Test func aSmartListLengthIsItsMinutes() {
        var list = SmartList(name: "x", minMinutes: 20, maxMinutes: 45)
        #expect(list.length == .between20and45)
        list.length = .under10
        #expect(list.minMinutes == nil && list.maxMinutes == 10)
        list.length = .any
        #expect(list.criteria == "Every video read")
    }

    @Test func aPairedProfileCarriesTheImportedHistoryOrNone() throws {
        let archive = HistoryArchive(entries: [.init(id: "abcdefghijk", title: "Old", date: Date(timeIntervalSince1970: 1000))])
        let profile = KodaProfile(kind: .device, name: "A")
        let sent = PairedProfile(profile: profile, library: Data(), digests: [:], archive: archive)
        #expect(try JSONDecoder().decode(PairedProfile.self, from: JSONEncoder().encode(sent)).archive == archive)
        // An older iPhone sends none.
        let old = PairedProfile(profile: profile, library: Data(), digests: [:])
        #expect(try JSONDecoder().decode(PairedProfile.self, from: JSONEncoder().encode(old)).archive == nil)
    }
}

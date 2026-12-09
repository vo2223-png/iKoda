import Foundation
import Testing
@testable import KodaCore

@Suite struct PlaylistImportTests {
    @Test func readsASpotifyExport() {
        let csv = "\u{FEFF}Track URI,Track Name,Album Name,Artist Name(s),Duration (ms)\r\n"
            + "spotify:track:1,\"Hello, Goodbye\",Magical Mystery Tour,The Beatles,208000\r\n"
            + "spotify:track:2,Levitating,Future Nostalgia,Dua Lipa;DaBaby,203000\r\n"
        let tracks = PlaylistImport.parse(csv)
        #expect(tracks == [
            ImportedTrack(title: "Hello, Goodbye", artist: "The Beatles"),
            ImportedTrack(title: "Levitating", artist: "Dua Lipa"),
        ])
    }

    @Test func readsAnAppleMusicStyleHeader() {
        let tracks = PlaylistImport.parse("Name,Artist,Album\nSunflower,Post Malone,Spider-Verse\n")
        #expect(tracks == [ImportedTrack(title: "Sunflower", artist: "Post Malone")])
    }

    @Test func readsPlainLines() {
        let text = "Daft Punk - One More Time\n\nRadiohead – Weird Fishes\nJust A Title\n"
        #expect(PlaylistImport.parse(text) == [
            ImportedTrack(title: "One More Time", artist: "Daft Punk"),
            ImportedTrack(title: "Weird Fishes", artist: "Radiohead"),
            ImportedTrack(title: "Just A Title", artist: ""),
        ])
    }

    @Test func quotedFieldsKeepTheirLineBreaksAndQuotes() {
        let rows = PlaylistImport.csvRows("a,\"b\nc\",\"say \"\"hi\"\"\"\nd,e,f")
        #expect(rows == [["a", "b\nc", "say \"hi\""], ["d", "e", "f"]])
    }

    @Test func matchesTheSameSongDespiteFeaturesAndReissues() {
        let results = [
            Song(id: "video", title: "Levitating", artistLine: "Dua Lipa", isVideo: true),
            Song(id: "audio", title: "Levitating (feat. DaBaby)", artistLine: "Dua Lipa, DaBaby"),
        ]
        let track = ImportedTrack(title: "Levitating - Remastered 2021", artist: "Dua Lipa")
        #expect(PlaylistImport.match(track, in: results)?.id == "audio")
    }

    @Test func aDifferentSongOrArtistIsNotAMatch() {
        let results = [
            Song(id: "1", title: "Hello", artistLine: "Lionel Richie"),
            Song(id: "2", title: "Hello Again", artistLine: "Adele"),
        ]
        #expect(PlaylistImport.match(ImportedTrack(title: "Hello", artist: "Adele"), in: results) == nil)
        #expect(PlaylistImport.match(ImportedTrack(title: "Hello", artist: ""), in: results)?.id == "1")
    }
}

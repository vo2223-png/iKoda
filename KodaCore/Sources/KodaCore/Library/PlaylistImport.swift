import Foundation

/// A song as another service's export names it, before Koda has found it on YouTube Music.
public struct ImportedTrack: Hashable, Sendable {
    public var title: String
    public var artist: String

    public init(title: String, artist: String) {
        self.title = title
        self.artist = artist
    }

    /// What to ask YouTube Music for.
    public var query: String { artist.isEmpty ? title : "\(title) \(artist)" }
}

/// Reads a playlist exported by Spotify (Exportify, TuneMyMusic and the like), Apple Music or
/// by hand, and says which YouTube Music result is the same song. Matching is strict on purpose:
/// a track with no match is listed for the listener, never replaced by a guess.
public enum PlaylistImport {
    /// CSV with a header naming the title and artist columns, else one song per line as
    /// "Artist - Title" (a line with no dash is a title alone).
    public static func parse(_ text: String) -> [ImportedTrack] {
        let rows = csvRows(text.replacingOccurrences(of: "\u{FEFF}", with: ""))
        if let header = rows.first, let columns = columns(in: header) {
            return rows.dropFirst().compactMap { row in
                let title = column(columns.title, in: row)
                guard !title.isEmpty else { return nil }
                return ImportedTrack(title: title, artist: artistName(column(columns.artist, in: row)))
            }
        }
        return text.split(whereSeparator: \.isNewline).compactMap { line in
            let line = line.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { return nil }
            for dash in [" - ", " – ", " — "] {
                if let range = line.range(of: dash) {
                    let artist = line[..<range.lowerBound].trimmingCharacters(in: .whitespaces)
                    let title = line[range.upperBound...].trimmingCharacters(in: .whitespaces)
                    if !artist.isEmpty, !title.isEmpty { return ImportedTrack(title: title, artist: artist) }
                }
            }
            return ImportedTrack(title: line, artist: "")
        }
    }

    /// The first of the results that is this track: the same title once the extras in
    /// brackets are set aside, and the track's artist among the result's. Songs are
    /// preferred over music videos, as the audio is what a playlist wants.
    public static func match(_ track: ImportedTrack, in results: [Song]) -> Song? {
        let title = LibrarySearch.fold(plainTitle(track.title))
        let artist = LibrarySearch.fold(track.artist)
        let matches = results.filter { song in
            guard LibrarySearch.fold(plainTitle(song.title)) == title else { return false }
            return artist.isEmpty || LibrarySearch.fold(song.artistLine).contains(artist)
        }
        return matches.first { !$0.isVideo } ?? matches.first
    }

    // MARK: Pieces

    /// "Song (feat. X) - Remastered 2011" is "Song": the features and the reissue label differ
    /// between services while the song doesn't.
    static func plainTitle(_ title: String) -> String {
        var text = title
        for pair in [("(", ")"), ("[", "]")] {
            while let open = text.range(of: pair.0), let close = text.range(of: pair.1, range: open.upperBound..<text.endIndex) {
                let inside = LibrarySearch.fold(String(text[open.upperBound..<close.lowerBound]))
                guard ["feat", "ft", "with", "remaster", "deluxe", "bonus"].contains(where: inside.hasPrefix)
                        || inside.contains("remaster") else { break }
                text.removeSubrange(open.lowerBound..<close.upperBound)
            }
        }
        if let dash = text.range(of: " - "), LibrarySearch.fold(String(text[dash.upperBound...])).contains("remaster") {
            text = String(text[..<dash.lowerBound])
        }
        return text.trimmingCharacters(in: .whitespaces)
    }

    /// Spotify lists every artist, separated by ";" or ","; the first is the one to search for.
    private static func artistName(_ text: String) -> String {
        let first = text.split(whereSeparator: { $0 == ";" }).first.map(String.init) ?? text
        return first.trimmingCharacters(in: .whitespaces)
    }

    private static func columns(in header: [String]) -> (title: Int, artist: Int?)? {
        let names = header.map { LibrarySearch.fold($0).trimmingCharacters(in: .whitespaces) }
        guard let title = names.firstIndex(where: { ["track name", "track", "title", "song", "song name", "name"].contains($0) })
        else { return nil }
        let artist = names.firstIndex { ["artist name(s)", "artist name", "artist", "artists", "artist(s)"].contains($0) }
        // A header is a header only if it names both, or the title column is clearly a song's.
        guard artist != nil || names[title] != "name" else { return nil }
        return (title, artist)
    }

    private static func column(_ index: Int?, in row: [String]) -> String {
        guard let index, row.indices.contains(index) else { return "" }
        return row[index].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// RFC 4180: quoted fields may hold commas, line breaks and doubled quotes.
    static func csvRows(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var quoted = false
        var characters = text.makeIterator()
        var pending = characters.next()
        while let c = pending {
            pending = characters.next()
            if quoted {
                if c == "\"" {
                    if pending == "\"" { field.append("\""); pending = characters.next() } else { quoted = false }
                } else {
                    field.append(c)
                }
            } else if c == "\"" {
                quoted = true
            } else if c == "," {
                row.append(field); field = ""
            } else if c.isNewline {
                row.append(field); field = ""
                if !(row.count == 1 && row[0].isEmpty) { rows.append(row) }
                row = []
            } else {
                field.append(c)
            }
        }
        if !field.isEmpty || !row.isEmpty { row.append(field); rows.append(row) }
        return rows
    }
}

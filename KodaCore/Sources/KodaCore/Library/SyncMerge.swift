import Foundation

/// What one device wrote about a profile's library for the others to read: its whole state, and
/// when each thing in it arrived or went. Each device writes only its own file, so two devices never
/// overwrite each other's.
nonisolated struct SyncFile: Codable, Sendable {
    var format = 1
    var device: String
    var written: Date
    var present: [String: Date]
    var gone: [String: Date]
    var snapshot: Library.Snapshot
    var history: [PlayEvent]
}

/// What this device remembers of its own last sync: when each thing it holds arrived (`present`),
/// and when each thing it removed went (`gone`). Comparing the library with this is how a removal is
/// told from something never there, without every like and save having to report itself.
nonisolated struct SyncLedger: Codable, Equatable, Sendable {
    var present: [String: Date] = [:]
    var gone: [String: Date] = [:]
}

/// Brings the libraries other devices wrote into this one, and works out what this one's file should
/// say. Pure: it reads and writes nothing, so two devices can be played against each other in a test.
///
/// Each list is a set of things with a time. A thing one device holds that this one lacks is added,
/// unless this one removed it later. A thing one device removed goes from this one, unless this one
/// added it later. Where the two disagree on a thing both hold, the newer edit wins; where they
/// cannot be told apart (play counts, listening time) the larger figure wins, so nothing is counted
/// twice. Nothing is ever removed without a removal that was recorded.
nonisolated struct SyncMerge {
    struct State: Sendable {
        var snapshot: Library.Snapshot
        var history: [PlayEvent]
    }

    private(set) var state: State
    private(set) var ledger: SyncLedger
    private let remotes: [(file: SyncFile, state: State)]
    private let now: Date

    /// A removal is remembered this long; a device away for longer may bring the thing back.
    static let goneLifetime: TimeInterval = 365 * 24 * 3600

    init(local: State, ledger: SyncLedger, remotes: [SyncFile], now: Date) {
        state = local
        self.ledger = ledger
        self.remotes = remotes.map { ($0, State(snapshot: $0.snapshot, history: $0.history)) }
        self.now = now
    }

    /// Only what this device did since it last synced: new things arrived, missing ones were removed.
    /// Reads no other device, so it can be run as the library changes and not only when it syncs.
    mutating func stamp() { _ = lists() }

    mutating func run() {
        let plays = lists()
        trimToLimits()
        mergeProgress()
        mergeStats(newPlays: plays)
        mergeDays()
        if !plays.isEmpty { rebuildRecent(newPlays: plays) }
        ledger.gone = ledger.gone.filter { now.timeIntervalSince($0.value) < Self.goneLifetime }
    }

    /// Every list of things; returns the plays that arrived.
    private mutating func lists() -> [PlayEvent] {
        list("liked", \.snapshot.liked) { $0.id }
        list("album", \.snapshot.albums) { $0.id }
        list("playlist", \.snapshot.playlists) { $0.id }
        list("artist", \.snapshot.artists) { $0.id }
        list("pin", \.snapshot.pins, front: false) { $0.id }
        list("watched", \.snapshot.watched) { $0.id }
        list("moment", \.snapshot.savedMoments, resolve: Self.fillingNote) { $0.id.uuidString }
        list("uplaylist", \.snapshot.userPlaylists, resolve: { $1.modified > $0.modified ? $1 : $0 }) { $0.id.uuidString }
        list("vplaylist", \.snapshot.videoPlaylists, resolve: { $1.modified > $0.modified ? $1 : $0 }) { $0.id.uuidString }
        list("smart", \.snapshot.smartLists, front: false, resolve: { $1.modified > $0.modified ? $1 : $0 }) { $0.id.uuidString }
        list("aside", \.snapshot.setAside) { $0.id }
        list("fchannel", \.snapshot.favoriteChannels) { $0 }
        list("hsong", \.snapshot.notInterested.songs) { $0.id }
        list("hartist", \.snapshot.notInterested.artists) { $0.id ?? "n:" + $0.name.lowercased() }
        list("hvideo", \.snapshot.notInterested.videos) { $0.id }
        list("hchannel", \.snapshot.notInterested.channels) { $0.id ?? "n:" + $0.name.lowercased() }
        list("tartist", \.snapshot.taste.artists) { $0.id }
        list("tgenre", \.snapshot.taste.genres) { $0 }
        list("tsong", \.snapshot.taste.songs) { $0.id }
        list("search", \.snapshot.searches, front: false) { $0 }
        return list("play", \.history) { $0.id.uuidString }
    }

    private mutating func trimToLimits() {
        state.history = Self.newestFirst(state.history, by: \.date, id: \.id.uuidString)
        if state.history.count > Library.historyLimit { state.history.removeLast(state.history.count - Library.historyLimit) }
        if state.snapshot.watched.count > Library.watchedLimit { state.snapshot.watched.removeLast(state.snapshot.watched.count - Library.watchedLimit) }
        if state.snapshot.searches.count > Library.searchLimit { state.snapshot.searches.removeLast(state.snapshot.searches.count - Library.searchLimit) }
        if state.snapshot.taste.artists.count > TasteProfile.maxArtists { state.snapshot.taste.artists.removeLast(state.snapshot.taste.artists.count - TasteProfile.maxArtists) }
        if state.snapshot.taste.songs.count > TasteProfile.maxSongs { state.snapshot.taste.songs.removeLast(state.snapshot.taste.songs.count - TasteProfile.maxSongs) }
    }

    // MARK: A list of things

    /// Merge one list. `prefix` names it in the ledger; `front` says whether what arrives goes ahead of
    /// what is here (newest first) or after it (a list in the order it was made). Returns what arrived.
    @discardableResult
    private mutating func list<Item>(_ prefix: String, _ path: WritableKeyPath<State, [Item]>, front: Bool = true,
                                     resolve: ((Item, Item) -> Item)? = nil, key: (Item) -> String) -> [Item] {
        let tag = prefix + ":"
        var items = state[keyPath: path]
        var index: [String: Int] = [:]
        for (i, item) in items.enumerated() { index[key(item)] = i }

        // What this device did since it last synced: new things arrived, missing ones were removed.
        for k in index.keys where ledger.present[tag + k] == nil {
            ledger.present[tag + k] = now
            ledger.gone[tag + k] = nil
        }
        for full in ledger.present.keys where full.hasPrefix(tag) && index[String(full.dropFirst(tag.count))] == nil {
            ledger.present[full] = nil
            ledger.gone[full] = now
        }

        var removed = Set<String>()
        var arrived: [String: (item: Item, stamp: Date, order: Int)] = [:]
        func holds(_ k: String) -> Bool { arrived[k] != nil || (index[k] != nil && !removed.contains(k)) }

        for remote in remotes {
            for item in remote.state[keyPath: path] {
                let k = key(item), full = tag + k
                let stamp = remote.file.present[full] ?? .distantPast
                if let g = ledger.gone[full], g >= stamp { continue }
                if let i = index[k] {
                    if removed.remove(k) != nil { ledger.gone[full] = nil }
                    if let resolve { items[i] = resolve(items[i], item) }
                } else if let known = arrived[k] {
                    if stamp > known.stamp { arrived[k] = (known.item, stamp, known.order) }
                } else {
                    arrived[k] = (item, stamp, arrived.count)
                    ledger.gone[full] = nil
                }
                let held = arrived[k]?.stamp ?? .distantPast
                ledger.present[full] = max(ledger.present[full] ?? .distantPast, stamp, held)
            }
            for (full, g) in remote.file.gone where full.hasPrefix(tag) {
                let k = String(full.dropFirst(tag.count))
                if holds(k), (ledger.present[full] ?? .distantPast) < g {
                    if arrived[k] != nil { arrived[k] = nil } else { removed.insert(k) }
                    ledger.present[full] = nil
                    ledger.gone[full] = max(ledger.gone[full] ?? .distantPast, g)
                } else if !holds(k) {
                    ledger.gone[full] = max(ledger.gone[full] ?? .distantPast, g)
                }
            }
        }

        let kept = items.filter { !removed.contains(key($0)) }
        let new = arrived.values.sorted { ($0.stamp, -$0.order) > ($1.stamp, -$1.order) }.map(\.item)
        state[keyPath: path] = front ? new + kept : kept + new
        return new
    }

    /// The two copies of a saved moment: the note, if only one has it.
    private static func fillingNote(_ mine: SavedMoment, _ theirs: SavedMoment) -> SavedMoment {
        guard mine.note.isEmpty, !theirs.note.isEmpty else { return mine }
        var moment = mine
        moment.note = theirs.note
        return moment
    }

    private static func newestFirst<T>(_ items: [T], by date: KeyPath<T, Date>, id: KeyPath<T, String>) -> [T] {
        items.sorted { ($0[keyPath: date], $0[keyPath: id]) > ($1[keyPath: date], $1[keyPath: id]) }
    }

    // MARK: What is counted, not listed

    /// How far each watched video got: where it was left last, when both say when, else the further one.
    private mutating func mergeProgress() {
        let ids = Set(state.snapshot.watched.map(\.id))
        var progress = state.snapshot.videoProgress.filter { ids.contains($0.key) }
        for remote in remotes {
            for (id, theirs) in remote.state.snapshot.videoProgress where ids.contains(id) {
                guard let mine = progress[id] else {
                    progress[id] = theirs
                    continue
                }
                // A dated position was written after dates began, so it is newer than an undated one, whatever
                // the positions say: comparing positions kept an old undated spot over a newer dated one.
                switch (mine.updated, theirs.updated) {
                case let (ours?, when?):
                    if when > ours { progress[id] = theirs }
                case (nil, _?):
                    progress[id] = theirs
                case (_?, nil):
                    break
                case (nil, nil):
                    if theirs.position > mine.position { progress[id] = theirs }
                }
            }
        }
        state.snapshot.videoProgress = progress
    }

    /// Plays: each play that arrived adds one to its song, and the larger of the two counts wins, so
    /// a play both devices already counted is not counted again. Listening time, which cannot be told
    /// apart per play, takes the larger figure.
    private mutating func mergeStats(newPlays: [PlayEvent]) {
        var arrived: [String: (song: Song, count: Int, first: Date, last: Date)] = [:]
        for event in newPlays {
            let known = arrived[event.song.id]
            arrived[event.song.id] = (event.song, (known?.count ?? 0) + 1, min(known?.first ?? event.date, event.date), max(known?.last ?? event.date, event.date))
        }
        for (id, new) in arrived {
            var stats = state.snapshot.songStats[id] ?? SongStats(song: new.song, firstPlayed: new.first)
            stats.plays += new.count
            stats.firstPlayed = min(stats.firstPlayed, new.first)
            stats.lastPlayed = max(stats.lastPlayed, new.last)
            state.snapshot.songStats[id] = stats
        }
        for remote in remotes {
            for (id, theirs) in remote.state.snapshot.songStats {
                guard var mine = state.snapshot.songStats[id] else {
                    state.snapshot.songStats[id] = theirs
                    continue
                }
                mine.plays = max(mine.plays, theirs.plays)
                mine.seconds = max(mine.seconds, theirs.seconds)
                mine.firstPlayed = min(mine.firstPlayed, theirs.firstPlayed)
                mine.lastPlayed = max(mine.lastPlayed, theirs.lastPlayed)
                state.snapshot.songStats[id] = mine
            }
        }
    }

    /// Listening per day, lyric timing and when things were saved: what one has and the other lacks,
    /// and for a day, the longer.
    private mutating func mergeDays() {
        for remote in remotes {
            let theirs = remote.state.snapshot
            for (day, seconds) in theirs.dailyListening { state.snapshot.dailyListening[day] = max(state.snapshot.dailyListening[day] ?? 0, seconds) }
            for (id, offset) in theirs.lyricsOffsets where state.snapshot.lyricsOffsets[id] == nil { state.snapshot.lyricsOffsets[id] = offset }
            for (key, date) in theirs.savedDates { state.snapshot.savedDates[key] = min(state.snapshot.savedDates[key] ?? date, date) }
        }
        let kept = Set(state.snapshot.albums.map { "album:" + $0.id } + state.snapshot.playlists.map { "playlist:" + $0.id })
        state.snapshot.savedDates = state.snapshot.savedDates.filter { kept.contains($0.key) }
    }

    /// Recently Played, with songs played on the other device put where their last play falls.
    private mutating func rebuildRecent(newPlays: [PlayEvent]) {
        var last: [String: Date] = [:]
        for event in state.history where last[event.song.id] == nil { last[event.song.id] = event.date }
        var seen = Set<String>()
        let candidates = (state.snapshot.recent + newPlays.map(\.song)).filter { seen.insert($0.id).inserted }
        let ordered = candidates.enumerated().sorted {
            let a = last[$0.element.id] ?? state.snapshot.songStats[$0.element.id]?.lastPlayed ?? .distantPast
            let b = last[$1.element.id] ?? state.snapshot.songStats[$1.element.id]?.lastPlayed ?? .distantPast
            return a != b ? a > b : $0.offset < $1.offset
        }
        state.snapshot.recent = ordered.prefix(Library.recentLimit).map(\.element)
    }
}

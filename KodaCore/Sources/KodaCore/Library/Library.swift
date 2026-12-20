import Foundation
import Observation

/// What one profile keeps on this device: songs they liked, albums, playlists and artists
/// they saved, playlists they made, what they played and searched, how long they listened
/// and what they asked not to be offered. Two JSON files in the profile's folder: the
/// library, and the dated history of plays, which grows and changes on its own.
///
/// One `Library` serves the whole app; switching profile points it at another folder with
/// `open(directory:)`, so views holding it see the new profile's library at once.
@MainActor
@Observable
public final class Library {
    public private(set) var liked: [Song] = []
    public private(set) var albums: [AlbumSummary] = []
    public private(set) var playlists: [PlaylistSummary] = []
    public private(set) var artists: [ArtistSummary] = []
    /// Most recent first, one entry per song.
    public private(set) var recent: [Song] = []
    /// Every play, newest first, with when it happened; capped at `historyLimit`.
    public private(set) var history: [PlayEvent] = []
    public private(set) var searches: [String] = []
    /// Playlists made on this device, newest first.
    public private(set) var userPlaylists: [UserPlaylist] = []
    /// Play counts and listening time per song, by video id.
    public private(set) var songStats: [String: SongStats] = [:]
    /// Seconds listened per day, keyed `yyyy-MM-dd` in the device's time zone.
    public private(set) var dailyListening: [String: TimeInterval] = [:]
    /// Seconds to shift synced lyrics by, per video id; positive shows lines later.
    public private(set) var lyricsOffsets: [String: TimeInterval] = [:]
    /// Songs and artists the listener doesn't want offered again.
    public private(set) var notInterested = NotInterested()
    /// The artists, genres and songs picked in taste setup.
    public private(set) var taste = TasteProfile()
    /// Videos watched, most recent first, one entry each: Continue Watching, and what a
    /// signed-out video Home is built from.
    public private(set) var watched: [Video] = []
    /// How far each watched video got, by id: the bars on its frame and where it starts again.
    public private(set) var videoProgress: [String: VideoProgress] = [:]
    /// Passages of videos the listener kept, newest first.
    public private(set) var savedMoments: [SavedMoment] = []
    /// Playlists of videos made here, newest first.
    public internal(set) var videoPlaylists: [VideoPlaylist] = []
    /// Saved filters over the videos read, in the order made.
    public internal(set) var smartLists: [SmartList] = []
    /// Watch Later videos set aside, newest first.
    public internal(set) var setAside: [SetAsideVideo] = []
    /// Channels the listener starred, by id, newest first; they lead the Channels page.
    public internal(set) var favoriteChannels: [String] = []
    /// The videos the Subscriptions feed held when it was last left, newest first; nil until it has been.
    public private(set) var subscriptionsSeen: [String]?
    /// What the listener pinned to the top of Library, in the order pinned.
    public private(set) var pins: [Pin] = []
    /// When each saved album and playlist arrived here, keyed `album:<id>` and `playlist:<id>`,
    /// so Recently Added can put the two kinds in one order. What was saved before Koda kept
    /// these has none.
    public private(set) var savedDates: [String: Date] = [:]
    /// The newest play taken from a Koda for Android backup, so importing the same backup,
    /// or a later one that repeats its history, never counts a play twice.
    private var androidPlaysImportedThrough: Date?

    /// Told about the listener's own likes and saves, not about ones `mergeAccount` brings in:
    /// for sending them to a signed-in account.
    @ObservationIgnored public var onChange: ((LibraryChange) -> Void)?
    /// Called after every change to the library or its history, once it has been handed to be written.
    /// iCloud sync notes what changed from it (`LibrarySync`).
    @ObservationIgnored public var onSaved: (() -> Void)?
    /// What this device is called in what it records of itself ("iPhone", "iPad", "Mac"), for telling
    /// where a video was last watched.
    @ObservationIgnored public var deviceName: String?
    /// Told when a playlist made here is created, deleted or edited, for keeping its copy on a
    /// signed-in account (`PlaylistSync`).
    @ObservationIgnored public var onPlaylistsChange: (() -> Void)?

    /// The folder the library is read from and written to; nil keeps it in memory only.
    public private(set) var directory: URL?
    private var file: URL? { directory?.appending(path: "library.json") }
    private var historyFile: URL? { directory?.appending(path: "history.json") }
    nonisolated static let recentLimit = 200
    nonisolated static let searchLimit = 20
    nonisolated static let watchedLimit = 200
    nonisolated static let historyLimit = 3000
    /// Listening time arrives every few seconds; it is written with the next change or `flush()`.
    @ObservationIgnored private var hasUnsavedListening = false
    @ObservationIgnored private var pendingLibrary = false
    @ObservationIgnored private var pendingHistory = false
    @ObservationIgnored private let libraryClock = SaveClock()
    @ObservationIgnored private let historyClock = SaveClock()

    public init(directory: URL?) {
        self.directory = directory
        load()
    }

    /// Switch to the library kept in `directory`, writing what the current one still holds first.
    public func open(directory: URL?) {
        guard directory != self.directory else { return }
        flush(force: true)
        self.directory = directory
        apply(Snapshot())
        history = []
        load()
    }

    // MARK: Songs

    public func isLiked(_ song: Song) -> Bool { liked.contains { $0.id == song.id } }

    public func toggleLike(_ song: Song) {
        setLiked(song, !isLiked(song))
    }

    public func setLiked(_ song: Song, _ isLiked: Bool) {
        let index = liked.firstIndex { $0.id == song.id }
        switch (isLiked, index) {
        case (true, nil): liked.insert(song, at: 0)
        case (false, let index?): liked.remove(at: index)
        default: return
        }
        save()
        onChange?(.liked(song, isLiked))
    }

    public func recordPlay(_ song: Song, at date: Date = Date()) {
        recent.removeAll { $0.id == song.id }
        recent.insert(song, at: 0)
        if recent.count > Self.recentLimit { recent.removeLast(recent.count - Self.recentLimit) }
        history.insert(PlayEvent(song: song, date: date), at: 0)
        if history.count > Self.historyLimit { history.removeLast(history.count - Self.historyLimit) }
        var stats = songStats[song.id] ?? SongStats(song: song, firstPlayed: date)
        stats.song = song
        stats.plays += 1
        stats.lastPlayed = date
        songStats[song.id] = stats
        save()
        saveHistory()
    }

    /// Credit `seconds` of listening to `song` on the day of `date`.
    public func addListening(_ seconds: TimeInterval, to song: Song, at date: Date = Date()) {
        guard seconds > 0 else { return }
        var stats = songStats[song.id] ?? SongStats(song: song, firstPlayed: date)
        stats.seconds += seconds
        songStats[song.id] = stats
        dailyListening[Self.dayKey(date), default: 0] += seconds
        hasUnsavedListening = true
    }

    /// Write, now and on this thread, whatever hasn't reached the disk yet: for when the app is
    /// leaving the screen and may be suspended before a background write would run.
    public func flush(force: Bool = false) {
        if pendingLibrary || hasUnsavedListening || force { writeLibrary(snapshot()) }
        if pendingHistory || force { writeHistory(history) }
    }

    public func clearHistory() {
        recent = []
        history = []
        watched = []
        videoProgress = [:]
        if let directory {
            // The transcripts are what was watched, so they go. What the AI wrote (summaries, chapter
            // lines, comment insights) is kept: it is slow or costs money to make again.
            TranscriptIndex.clear(in: directory)
        }
        save()
        saveHistory()
    }

    /// Forget one play. A song with no play left in the history leaves Recently Played too.
    /// Every play of a run at once, as History removes a "3×" row.
    public func removeFromHistory(_ run: PlayRun) {
        for event in run.events { removeFromHistory(event.id) }
    }

    public func removeFromHistory(_ id: PlayEvent.ID) {
        guard let index = history.firstIndex(where: { $0.id == id }) else { return }
        let songId = history.remove(at: index).song.id
        if !history.contains(where: { $0.song.id == songId }) {
            recent.removeAll { $0.id == songId }
            save()
        }
        saveHistory()
    }

    /// Forget play counts and listening time; history and likes stay.
    public func clearStats() {
        songStats = [:]
        dailyListening = [:]
        save()
    }

    public func plays(of song: Song) -> Int { songStats[song.id]?.plays ?? 0 }

    // MARK: Not interested

    public func isHidden(_ song: Song) -> Bool { notInterested.hides(song) }
    public func isHidden(artist: ArtistRef) -> Bool { notInterested.hides(artist) }

    /// Songs that may be offered: without the ones the listener asked not to hear.
    public func offerable(_ songs: [Song]) -> [Song] {
        notInterested.isEmpty ? songs : songs.filter { !notInterested.hides($0) }
    }

    public func hide(_ song: Song) {
        guard !notInterested.songs.contains(where: { $0.id == song.id }) else { return }
        notInterested.songs.insert(song, at: 0)
        save()
    }

    public func hide(artist: ArtistRef) {
        guard !notInterested.hides(artist) else { return }
        notInterested.artists.insert(artist, at: 0)
        save()
    }

    public func unhide(_ song: Song) {
        notInterested.songs.removeAll { $0.id == song.id }
        save()
    }

    public func unhide(artist: ArtistRef) {
        notInterested.artists.removeAll { NotInterested.same($0, artist) }
        save()
    }

    // MARK: Hidden videos

    public func isHidden(_ video: Video) -> Bool { notInterested.hides(video) }
    public func isHidden(channel: ChannelRef) -> Bool { notInterested.hides(channel) }

    /// Videos that may be suggested: without the ones, or the channels, the viewer asked to stop seeing.
    public func offerable(_ videos: [Video]) -> [Video] {
        notInterested.videos.isEmpty && notInterested.channels.isEmpty ? videos : videos.filter { !notInterested.hides($0) }
    }

    public func hide(_ video: Video) {
        guard !notInterested.videos.contains(where: { $0.id == video.id }) else { return }
        notInterested.videos.insert(video, at: 0)
        save()
    }

    public func hide(channel: ChannelRef) {
        guard !notInterested.hides(channel) else { return }
        notInterested.channels.insert(channel, at: 0)
        save()
    }

    public func unhide(_ video: Video) {
        notInterested.videos.removeAll { $0.id == video.id }
        save()
    }

    public func unhide(channel: ChannelRef) {
        notInterested.channels.removeAll { NotInterested.same($0, channel) }
        save()
    }

    // MARK: Videos

    public func recordWatch(_ video: Video) {
        watched.removeAll { $0.id == video.id }
        watched.insert(video, at: 0)
        if watched.count > Self.watchedLimit {
            for dropped in watched[Self.watchedLimit...] { videoProgress[dropped.id] = nil }
            watched.removeLast(watched.count - Self.watchedLimit)
        }
        save()
    }

    /// Takes a watch back: the entry and how far it got, for a video kept out of history after it
    /// had started. (`removeWatched` also drops the transcript kept for it; this does not.)
    public func forgetWatch(_ id: String) {
        guard watched.contains(where: { $0.id == id }) else { return }
        watched.removeAll { $0.id == id }
        videoProgress[id] = nil
        save()
    }

    public func removeWatched(_ id: String) {
        watched.removeAll { $0.id == id }
        videoProgress[id] = nil
        if let directory { TranscriptIndex.remove(id, in: directory) }
        save()
    }

    /// Where a watched video got to. Only for one in `watched`: the bar belongs to its entry there.
    public func setProgress(_ position: TimeInterval, of duration: TimeInterval, for videoId: String) {
        guard duration > 0, position.isFinite, watched.contains(where: { $0.id == videoId }) else { return }
        let progress = VideoProgress(position: min(max(0, position), duration), duration: duration, device: deviceName, updated: Date())
        if let known = videoProgress[videoId], known.position == progress.position, known.duration == progress.duration { return }
        videoProgress[videoId] = progress
        save()
    }

    // MARK: New in Subscriptions

    /// What a feed counts as new: the videos it holds that it didn't when last left. Nothing is new
    /// before the first time it was left, or the whole feed would be.
    public nonisolated static func newVideoIDs(in ids: [String], since seen: [String]?) -> Set<String> {
        guard let seen else { return [] }
        let known = Set(seen)
        return Set(ids.filter { !known.contains($0) })
    }

    /// The feed was left holding these: they are not new next time. Older ones are kept (a video that
    /// slips off the end and back is not new), up to a few hundred.
    public func markSubscriptionsSeen(_ ids: [String]) {
        var kept = Set<String>()
        let merged = (ids + (subscriptionsSeen ?? [])).filter { kept.insert($0).inserted }.prefix(Self.subscriptionsSeenLimit)
        guard subscriptionsSeen != Array(merged) else { return }
        subscriptionsSeen = Array(merged)
        save()
    }

    static let subscriptionsSeenLimit = 600

    // MARK: Saved moments

    public func isSaved(_ videoId: String, at start: TimeInterval) -> Bool {
        savedMoments.contains { SavedMoment.same($0, videoId, start) }
    }

    /// Keep a passage; one already kept at that place in the video stays as it is.
    public func saveMoment(_ video: Video, at start: TimeInterval, quote: String) {
        guard !isSaved(video.id, at: start) else { return }
        savedMoments.insert(SavedMoment(video: video, start: start, quote: quote), at: 0)
        save()
    }

    public func removeMoment(_ id: UUID) {
        savedMoments.removeAll { $0.id == id }
        save()
    }

    /// The saved moment at this place in the video, if there is one: the bookmark button's toggle.
    public func removeMoment(_ videoId: String, at start: TimeInterval) {
        savedMoments.removeAll { SavedMoment.same($0, videoId, start) }
        save()
    }

    public func setNote(_ note: String, for id: UUID) {
        guard let index = savedMoments.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard savedMoments[index].note != trimmed else { return }
        savedMoments[index].note = trimmed
        save()
    }

    // MARK: Taste

    public func setTasteArtists(_ artists: [ArtistSummary]) {
        var seen = Set<String>()
        taste.artists = Array(artists.filter { seen.insert($0.id).inserted }.prefix(TasteProfile.maxArtists))
        save()
    }

    public func setTasteGenres(_ genres: [String]) {
        taste.genres = genres.filter(TasteProfile.genres.contains)
        save()
    }

    /// A song said yes to in the deck.
    public func keepTasteSong(_ song: Song) {
        taste.songs = Array(([song] + taste.songs.filter { $0.id != song.id }).prefix(TasteProfile.maxSongs))
        save()
    }

    public func dropTasteSong(_ song: Song) {
        taste.songs.removeAll { $0.id == song.id }
        save()
    }

    public func clearTaste() {
        taste = TasteProfile()
        save()
    }

    // MARK: Collections

    public func isSaved(album id: String) -> Bool { albums.contains { $0.id == id } }
    public func isSaved(playlist id: String) -> Bool { playlists.contains { $0.id == id } }
    public func isSaved(artist id: String) -> Bool { artists.contains { $0.id == id } }

    public func toggleSave(_ album: AlbumSummary, at date: Date = Date()) {
        let saved = toggle(album, in: &albums)
        savedDates[Self.savedKey(album: album.id)] = saved ? date : nil
        save()
        onChange?(.album(album, saved))
    }

    public func toggleSave(_ playlist: PlaylistSummary, at date: Date = Date()) {
        let saved = toggle(playlist, in: &playlists)
        savedDates[Self.savedKey(playlist: playlist.id)] = saved ? date : nil
        save()
        onChange?(.playlist(playlist, saved))
    }

    public func toggleSave(_ artist: ArtistSummary) {
        let saved = toggle(artist, in: &artists)
        save()
        onChange?(.artist(artist, saved))
    }

    /// Returns whether the item is saved afterwards.
    private func toggle<T: Identifiable>(_ item: T, in list: inout [T]) -> Bool {
        if let index = list.firstIndex(where: { $0.id == item.id }) {
            list.remove(at: index)
            return false
        }
        list.insert(item, at: 0)
        return true
    }

    /// Bring in what a signed-in account holds, without telling `onChange`: it came from there.
    /// What the account has and the library lacks is added in the account's order ahead of the
    /// rest; nothing here is removed, so a like made offline and not yet sent isn't lost.
    public func mergeAccount(liked accountLiked: [Song], albums accountAlbums: [AlbumSummary],
                             playlists accountPlaylists: [PlaylistSummary], artists accountArtists: [ArtistSummary],
                             at date: Date = Date()) {
        // What arrives now is dated now: the account doesn't say when it was saved there.
        for album in accountAlbums where !isSaved(album: album.id) { savedDates[Self.savedKey(album: album.id)] = date }
        for playlist in accountPlaylists where !isSaved(playlist: playlist.id) { savedDates[Self.savedKey(playlist: playlist.id)] = date }
        liked = Self.merged(accountLiked, into: liked)
        albums = Self.merged(accountAlbums, into: albums)
        playlists = Self.merged(accountPlaylists, into: playlists)
        artists = Self.merged(accountArtists, into: artists)
        save()
    }

    /// Remove what the account no longer holds, after `mergeAccount`, when the listener chose to
    /// mirror the account: likes and saves undone on another device go here too.
    public func dropMissing(liked keep: Set<String>?, albums keepAlbums: Set<String>?, playlists keepPlaylists: Set<String>?, artists keepArtists: Set<String>?) {
        if let keep { liked.removeAll { !keep.contains($0.id) } }
        if let keepAlbums { albums.removeAll { !keepAlbums.contains($0.id) } }
        if let keepPlaylists { playlists.removeAll { !keepPlaylists.contains($0.id) } }
        if let keepArtists { artists.removeAll { !keepArtists.contains($0.id) } }
        let kept = Set(albums.map { Self.savedKey(album: $0.id) } + playlists.map { Self.savedKey(playlist: $0.id) })
        savedDates = savedDates.filter { kept.contains($0.key) }
        save()
    }

    /// Saved albums and playlists in one list, newest first, as Music's Recently Added. Each
    /// list is already newest first, so the two are merged by when their items arrived; ones
    /// saved before Koda kept dates come last, each list in its own order.
    public var recentlyAdded: [MusicItem] {
        var items: [MusicItem] = []
        items.reserveCapacity(albums.count + playlists.count)
        var a = 0, p = 0
        while a < albums.count || p < playlists.count {
            let albumDate = a < albums.count ? savedDates[Self.savedKey(album: albums[a].id)] ?? .distantPast : nil
            let playlistDate = p < playlists.count ? savedDates[Self.savedKey(playlist: playlists[p].id)] ?? .distantPast : nil
            if let albumDate, albumDate >= playlistDate ?? .distantPast {
                items.append(.album(albums[a]))
                a += 1
            } else {
                items.append(.playlist(playlists[p]))
                p += 1
            }
        }
        return items
    }

    private static func savedKey(album id: String) -> String { "album:" + id }
    private static func savedKey(playlist id: String) -> String { "playlist:" + id }

    private static func merged<T: Identifiable>(_ incoming: [T], into list: [T]) -> [T] where T.ID == String {
        let known = Set(list.map(\.id))
        return incoming.filter { !known.contains($0.id) } + list
    }

    // MARK: Playlists made here

    public func userPlaylist(_ id: UUID) -> UserPlaylist? { userPlaylists.first { $0.id == id } }

    @discardableResult
    public func createPlaylist(named name: String, songs: [Song] = [], at date: Date = Date()) -> UserPlaylist {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let playlist = UserPlaylist(name: trimmed.isEmpty ? "New Playlist" : trimmed, songs: Self.unique(songs), created: date)
        userPlaylists.insert(playlist, at: 0)
        save()
        onPlaylistsChange?()
        return playlist
    }

    public func renamePlaylist(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        editPlaylist(id) { $0.name = trimmed }
    }

    public func deletePlaylist(_ id: UUID) {
        if let cover = playlistCoverFile(id) { try? FileManager.default.removeItem(at: cover) }
        userPlaylists.removeAll { $0.id == id }
        pins.removeAll { $0 == .userPlaylist(id) }
        save()
        onPlaylistsChange?()
    }

    /// Blank clears it.
    public func setPlaylistSummary(_ id: UUID, to summary: String) {
        let trimmed = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        editPlaylist(id) { $0.summary = trimmed.isEmpty ? nil : trimmed }
    }

    /// Where a playlist's photo is kept, beside this profile's library; nil without a folder.
    public func playlistCoverFile(_ id: UUID) -> URL? {
        directory?.appending(path: "PlaylistCovers/\(id.uuidString).jpg")
    }

    /// Keep `jpeg` as the playlist's photo; nil removes it and the mosaic comes back.
    public func setPlaylistCover(_ jpeg: Data?, for id: UUID) {
        guard let file = playlistCoverFile(id), userPlaylist(id) != nil else { return }
        if let jpeg {
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard (try? jpeg.write(to: file, options: .atomic)) != nil else { return }
        } else {
            try? FileManager.default.removeItem(at: file)
        }
        editPlaylist(id) {
            $0.hasCover = jpeg != nil
            $0.coverVersion += 1
        }
    }

    // MARK: Pins

    public func isPinned(_ pin: Pin) -> Bool { pins.contains { $0.id == pin.id } }

    /// Pinned to the end of the pins, as Music adds them; pinning again does nothing.
    public func pin(_ pin: Pin) {
        guard !isPinned(pin) else { return }
        pins.append(pin)
        save()
    }

    public func unpin(_ pin: Pin) {
        pins.removeAll { $0.id == pin.id }
        save()
    }

    public func togglePin(_ pin: Pin) {
        if isPinned(pin) { unpin(pin) } else { self.pin(pin) }
    }

    /// One place earlier (`by` -1) or later (+1) among the pins.
    public func movePin(_ pin: Pin, by offset: Int) {
        guard let index = pins.firstIndex(where: { $0.id == pin.id }) else { return }
        let target = index + offset
        guard pins.indices.contains(target) else { return }
        pins.swapAt(index, target)
        save()
    }

    /// Append the songs the playlist does not already hold; returns how many were added.
    @discardableResult
    public func add(_ songs: [Song], toPlaylist id: UUID) -> Int {
        var added = 0
        editPlaylist(id) { playlist in
            let known = Set(playlist.songs.map(\.id))
            let fresh = Self.unique(songs).filter { !known.contains($0.id) }
            playlist.songs += fresh
            added = fresh.count
        }
        return added
    }

    /// Take the songs out of the playlist wherever they are; returns how many rows went.
    @discardableResult
    public func remove(_ songs: [Song], fromPlaylist id: UUID) -> Int {
        let ids = Set(songs.map(\.id))
        var removed = 0
        editPlaylist(id) { playlist in
            let before = playlist.songs.count
            playlist.songs.removeAll { ids.contains($0.id) }
            removed = before - playlist.songs.count
        }
        return removed
    }

    public func removeSongs(atOffsets offsets: IndexSet, fromPlaylist id: UUID) {
        editPlaylist(id) { playlist in
            for index in offsets.sorted(by: >) where playlist.songs.indices.contains(index) {
                playlist.songs.remove(at: index)
            }
        }
    }

    public func moveSongs(fromOffsets source: IndexSet, toOffset destination: Int, inPlaylist id: UUID) {
        editPlaylist(id) { playlist in
            let valid = source.filter { playlist.songs.indices.contains($0) }
            guard !valid.isEmpty else { return }
            let moving = valid.map { playlist.songs[$0] }
            let insertAt = min(max(destination, 0), playlist.songs.count) - valid.filter { $0 < destination }.count
            for index in valid.reversed() { playlist.songs.remove(at: index) }
            playlist.songs.insert(contentsOf: moving, at: insertAt)
        }
    }

    private func editPlaylist(_ id: UUID, _ change: (inout UserPlaylist) -> Void) {
        guard let index = userPlaylists.firstIndex(where: { $0.id == id }) else { return }
        change(&userPlaylists[index])
        userPlaylists[index].modified = Date()
        save()
        onPlaylistsChange?()
    }

    private static func unique(_ songs: [Song]) -> [Song] {
        var seen = Set<String>()
        return songs.filter { seen.insert($0.id).inserted }
    }

    // MARK: Lyrics timing

    public func lyricsOffset(for songId: String) -> TimeInterval { lyricsOffsets[songId] ?? 0 }

    /// Rounded to a tenth of a second; zero removes the entry.
    public func setLyricsOffset(_ offset: TimeInterval, for songId: String) {
        let rounded = (offset * 10).rounded() / 10
        lyricsOffsets[songId] = rounded == 0 ? nil : rounded
        save()
    }

    // MARK: Search history

    public func recordSearch(_ query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        searches.removeAll { $0.caseInsensitiveCompare(trimmed) == .orderedSame }
        searches.insert(trimmed, at: 0)
        if searches.count > Self.searchLimit { searches.removeLast(searches.count - Self.searchLimit) }
        save()
    }

    public func removeSearch(_ query: String) {
        searches.removeAll { $0 == query }
        save()
    }

    public func clearSearches() {
        searches = []
        save()
    }

    // MARK: Days

    nonisolated static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// Seconds listened on the day of `date`.
    public func listening(on date: Date, calendar: Calendar = .current) -> TimeInterval {
        dailyListening[Self.dayKey(date, calendar: calendar)] ?? 0
    }

    /// Days in a row with any listening, ending today, or yesterday while today has none yet.
    public func streak(asOf date: Date = Date(), calendar: Calendar = .current) -> Int {
        var day = calendar.startOfDay(for: date)
        if listening(on: day, calendar: calendar) == 0, let yesterday = calendar.date(byAdding: .day, value: -1, to: day) {
            day = yesterday
        }
        var count = 0
        while listening(on: day, calendar: calendar) > 0 {
            count += 1
            guard let before = calendar.date(byAdding: .day, value: -1, to: day) else { break }
            day = before
        }
        return count
    }

    // MARK: Storage

    nonisolated struct Snapshot: Codable, Sendable {
        var liked: [Song] = []
        var albums: [AlbumSummary] = []
        var playlists: [PlaylistSummary] = []
        var artists: [ArtistSummary] = []
        var recent: [Song] = []
        var searches: [String] = []
        var userPlaylists: [UserPlaylist] = []
        var songStats: [String: SongStats] = [:]
        var dailyListening: [String: TimeInterval] = [:]
        var lyricsOffsets: [String: TimeInterval] = [:]
        var notInterested = NotInterested()
        var taste = TasteProfile()
        var watched: [Video] = []
        var videoProgress: [String: VideoProgress] = [:]
        var androidPlaysImportedThrough: Date?
        var pins: [Pin] = []
        var savedDates: [String: Date] = [:]
        var savedMoments: [SavedMoment] = []
        var subscriptionsSeen: [String]?
        var videoPlaylists: [VideoPlaylist] = []
        var smartLists: [SmartList] = []
        var setAside: [SetAsideVideo] = []
        var favoriteChannels: [String] = []

        init() {}

        // A file from an older version lacks the newer keys; each missing one starts empty rather than failing the whole file.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            liked = try c.decodeIfPresent([Song].self, forKey: .liked) ?? []
            albums = try c.decodeIfPresent([AlbumSummary].self, forKey: .albums) ?? []
            playlists = try c.decodeIfPresent([PlaylistSummary].self, forKey: .playlists) ?? []
            artists = try c.decodeIfPresent([ArtistSummary].self, forKey: .artists) ?? []
            recent = try c.decodeIfPresent([Song].self, forKey: .recent) ?? []
            searches = try c.decodeIfPresent([String].self, forKey: .searches) ?? []
            userPlaylists = try c.decodeIfPresent([UserPlaylist].self, forKey: .userPlaylists) ?? []
            songStats = try c.decodeIfPresent([String: SongStats].self, forKey: .songStats) ?? [:]
            dailyListening = try c.decodeIfPresent([String: TimeInterval].self, forKey: .dailyListening) ?? [:]
            lyricsOffsets = try c.decodeIfPresent([String: TimeInterval].self, forKey: .lyricsOffsets) ?? [:]
            notInterested = try c.decodeIfPresent(NotInterested.self, forKey: .notInterested) ?? NotInterested()
            taste = try c.decodeIfPresent(TasteProfile.self, forKey: .taste) ?? TasteProfile()
            watched = try c.decodeIfPresent([Video].self, forKey: .watched) ?? []
            videoProgress = try c.decodeIfPresent([String: VideoProgress].self, forKey: .videoProgress) ?? [:]
            androidPlaysImportedThrough = try c.decodeIfPresent(Date.self, forKey: .androidPlaysImportedThrough)
            // A pin of a kind a later version adds is dropped, not the whole file.
            pins = (try? c.decodeIfPresent([Lossy<Pin>].self, forKey: .pins))?.compactMap(\.value) ?? []
            savedDates = try c.decodeIfPresent([String: Date].self, forKey: .savedDates) ?? [:]
            savedMoments = try c.decodeIfPresent([SavedMoment].self, forKey: .savedMoments) ?? []
            subscriptionsSeen = try c.decodeIfPresent([String].self, forKey: .subscriptionsSeen)
            videoPlaylists = try c.decodeIfPresent([VideoPlaylist].self, forKey: .videoPlaylists) ?? []
            smartLists = try c.decodeIfPresent([SmartList].self, forKey: .smartLists) ?? []
            setAside = try c.decodeIfPresent([SetAsideVideo].self, forKey: .setAside) ?? []
            favoriteChannels = try c.decodeIfPresent([String].self, forKey: .favoriteChannels) ?? []
        }
    }

    private func load() {
        if let file, let data = try? Data(contentsOf: file),
           let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data) {
            apply(snapshot)
        }
        if let historyFile, let data = try? Data(contentsOf: historyFile),
           let events = try? JSONDecoder().decode([PlayEvent].self, from: data) {
            history = events
        }
    }

    private func apply(_ snapshot: Snapshot) {
        liked = snapshot.liked
        albums = snapshot.albums
        playlists = snapshot.playlists
        artists = snapshot.artists
        recent = snapshot.recent
        searches = snapshot.searches
        userPlaylists = snapshot.userPlaylists
        songStats = snapshot.songStats
        dailyListening = snapshot.dailyListening
        lyricsOffsets = snapshot.lyricsOffsets
        notInterested = snapshot.notInterested
        taste = snapshot.taste
        watched = snapshot.watched
        videoProgress = snapshot.videoProgress
        androidPlaysImportedThrough = snapshot.androidPlaysImportedThrough
        pins = snapshot.pins
        savedDates = snapshot.savedDates
        savedMoments = snapshot.savedMoments
        subscriptionsSeen = snapshot.subscriptionsSeen
        videoPlaylists = snapshot.videoPlaylists
        smartLists = snapshot.smartLists
        setAside = snapshot.setAside
        favoriteChannels = snapshot.favoriteChannels
    }

    /// Write the library a moment later, off the main thread, and only its newest state: with
    /// years of stats it is megabytes of JSON, which used to be encoded on the main thread after
    /// every like and every song.
    func save() {
        hasUnsavedListening = false
        guard let file else { return }
        pendingLibrary = true
        let version = libraryClock.next()
        let snapshot = snapshot()
        let clock = libraryClock
        Task.detached(priority: .utility) {
            try? await Task.sleep(for: .milliseconds(400))
            guard clock.isNewest(version), let data = try? JSONEncoder().encode(snapshot), clock.isNewest(version) else { return }
            try? data.write(to: file, options: .atomic)
        }
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            if self?.libraryClock.isNewest(version) == true { self?.pendingLibrary = false }
        }
        onSaved?()
    }

    private func saveHistory() {
        guard let historyFile else { return }
        pendingHistory = true
        let version = historyClock.next()
        let events = history
        let clock = historyClock
        Task.detached(priority: .utility) {
            try? await Task.sleep(for: .milliseconds(400))
            guard clock.isNewest(version), let data = try? JSONEncoder().encode(events), clock.isNewest(version) else { return }
            try? data.write(to: historyFile, options: .atomic)
        }
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            if self?.historyClock.isNewest(version) == true { self?.pendingHistory = false }
        }
        onSaved?()
    }

    /// Synchronous writes; each bumps its clock so a background write already scheduled for an
    /// older state can't land after it.
    private func writeLibrary(_ snapshot: Snapshot) {
        _ = libraryClock.next()
        pendingLibrary = false
        hasUnsavedListening = false
        guard let file, let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: file, options: .atomic)
    }

    private func writeHistory(_ events: [PlayEvent]) {
        _ = historyClock.next()
        pendingHistory = false
        guard let historyFile, let data = try? JSONEncoder().encode(events) else { return }
        try? data.write(to: historyFile, options: .atomic)
    }

    private func snapshot() -> Snapshot {
        var snapshot = Snapshot()
        snapshot.liked = liked
        snapshot.albums = albums
        snapshot.playlists = playlists
        snapshot.artists = artists
        snapshot.recent = recent
        snapshot.searches = searches
        snapshot.userPlaylists = userPlaylists
        snapshot.songStats = songStats
        snapshot.dailyListening = dailyListening
        snapshot.lyricsOffsets = lyricsOffsets
        snapshot.notInterested = notInterested
        snapshot.taste = taste
        snapshot.watched = watched
        snapshot.videoProgress = videoProgress
        snapshot.androidPlaysImportedThrough = androidPlaysImportedThrough
        snapshot.pins = pins
        snapshot.savedMoments = savedMoments
        snapshot.subscriptionsSeen = subscriptionsSeen
        snapshot.videoPlaylists = videoPlaylists
        snapshot.smartLists = smartLists
        snapshot.setAside = setAside
        snapshot.favoriteChannels = favoriteChannels
        snapshot.savedDates = savedDates
        return snapshot
    }

    // MARK: iCloud sync

    /// Everything `LibrarySync` merges, as the library holds it now.
    var syncState: SyncMerge.State { SyncMerge.State(snapshot: snapshot(), history: history) }

    /// Take the state a merge produced. It goes nowhere else: `onChange` is for the listener's own
    /// likes and saves, and these came from another device.
    func adopt(_ merged: SyncMerge.State) {
        apply(merged.snapshot)
        history = merged.history
        save()
        saveHistory()
    }

    // MARK: Backup

    public enum BackupError: LocalizedError {
        case notABackup

        public var errorDescription: String? { "This file isn't a Koda library backup." }
    }

    private static let backupFormat = "koda-ios-library"

    private struct Backup: Codable {
        var format: String
        var version: Int
        var exported: Date
        var library: Snapshot
        var history: [PlayEvent]?
    }

    /// Everything in the library as one JSON file, for keeping or moving to another device.
    public func backupData(at date: Date = Date()) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try? encoder.encode(Backup(format: Self.backupFormat, version: 2, exported: date, library: snapshot(), history: history))
    }

    /// Replace the library with a backup. Nothing changes unless the whole file reads as one.
    public func restore(from data: Data) throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let backup = try? decoder.decode(Backup.self, from: data), backup.format == Self.backupFormat else {
            throw BackupError.notABackup
        }
        apply(backup.library)
        // A version 1 backup has no dated history; the plays it knows of become one each, at their last play.
        history = backup.history ?? backup.library.recent.compactMap { song in
            backup.library.songStats[song.id].map { PlayEvent(song: song, date: $0.lastPlayed) }
        }
        save()
        saveHistory()
    }
}

/// Something the listener did to their library that a signed-in account should hear about.
public enum LibraryChange: Codable, Hashable, Sendable {
    case liked(Song, Bool)
    case album(AlbumSummary, Bool)
    case playlist(PlaylistSummary, Bool)
    case artist(ArtistSummary, Bool)

    public enum Kind: String, Codable, Sendable {
        case liked, album, playlist, artist
    }

    /// The item the change is about, whichever way it went.
    public struct Target: Hashable, Sendable {
        public var kind: Kind
        public var id: String
    }

    public var target: Target {
        switch self {
        case .liked(let song, _): Target(kind: .liked, id: song.id)
        case .album(let album, _): Target(kind: .album, id: album.id)
        case .playlist(let playlist, _): Target(kind: .playlist, id: playlist.id)
        case .artist(let artist, _): Target(kind: .artist, id: artist.id)
        }
    }

    /// Liked or saved, rather than undone.
    public var isOn: Bool {
        switch self {
        case .liked(_, let on), .album(_, let on), .playlist(_, let on), .artist(_, let on): on
        }
    }
}

/// One play of a song.
public struct PlayEvent: Identifiable, Hashable, Codable, Sendable {
    public let id: UUID
    public var song: Song
    public var date: Date

    public init(song: Song, date: Date, id: UUID = UUID()) {
        self.id = id
        self.song = song
        self.date = date
    }
}

/// One song played several times in a row, with nothing between: History shows it once, "3×".
public struct PlayRun: Identifiable, Hashable, Sendable {
    /// Newest first, as History lists them; never empty.
    public let events: [PlayEvent]

    public var id: UUID { events[0].id }
    public var song: Song { events[0].song }
    /// The latest of the plays.
    public var date: Date { events[0].date }
    public var count: Int { events.count }

    /// `events` (newest first) with each run of back-to-back plays of one song made one.
    public static func runs(_ events: [PlayEvent]) -> [PlayRun] {
        var runs: [[PlayEvent]] = []
        for event in events {
            if let last = runs.last?.last, last.song.id == event.song.id {
                runs[runs.count - 1].append(event)
            } else {
                runs.append([event])
            }
        }
        return runs.map(PlayRun.init(events:))
    }
}

/// What the listener asked not to be offered: whole songs, and artists, every song they lead
/// or appear on. Applies to what Koda suggests (Home, mixes, radio and autoplay), never to
/// what the listener picks themselves.
public struct NotInterested: Codable, Hashable, Sendable {
    /// Newest first.
    public var songs: [Song] = []
    public var artists: [ArtistRef] = []
    /// Kept out of the video Home feed and Up Next.
    public var videos: [Video] = []
    public var channels: [ChannelRef] = []

    public init() {}

    public var isEmpty: Bool { songs.isEmpty && artists.isEmpty && videos.isEmpty && channels.isEmpty }

    public func hides(_ song: Song) -> Bool {
        if songs.contains(where: { $0.id == song.id }) { return true }
        guard !artists.isEmpty else { return false }
        // Linked artists by channel id; a byline YouTube didn't link is matched on the whole line.
        let credited = song.artists.isEmpty ? [ArtistRef(id: nil, name: song.artistLine)] : song.artists
        return credited.contains(where: hides)
    }

    public func hides(_ artist: ArtistRef) -> Bool {
        artists.contains { Self.same($0, artist) }
    }

    /// A video is hidden on its own or with its channel.
    public func hides(_ video: Video) -> Bool {
        if videos.contains(where: { $0.id == video.id }) { return true }
        guard !channels.isEmpty, let channel = video.channel else { return false }
        return hides(channel)
    }

    public func hides(_ channel: ChannelRef) -> Bool {
        channels.contains { Self.same($0, channel) }
    }

    /// The same channel: by id when both have one, otherwise by name.
    static func same(_ a: ChannelRef, _ b: ChannelRef) -> Bool {
        if let x = a.id, let y = b.id { return x == y }
        return a.name.compare(b.name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }

    /// The same artist: by channel id when both have one, otherwise by name.
    static func same(_ a: ArtistRef, _ b: ArtistRef) -> Bool {
        if let x = a.id, let y = b.id { return x == y }
        return a.name.compare(b.name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        songs = try c.decodeIfPresent([Song].self, forKey: .songs) ?? []
        artists = try c.decodeIfPresent([ArtistRef].self, forKey: .artists) ?? []
        videos = try c.decodeIfPresent([Video].self, forKey: .videos) ?? []
        channels = try c.decodeIfPresent([ChannelRef].self, forKey: .channels) ?? []
    }
}

// MARK: - Koda for Android

/// What an Android import added, to tell the listener.
public struct AndroidImportSummary: Sendable, Equatable {
    public var likedSongs = 0
    public var plays = 0
    public var playlists = 0
    public var saved = 0
    public var searches = 0

    public var isEmpty: Bool { likedSongs + plays + playlists + saved + searches == 0 }
}

extension Library {
    /// Add a Koda for Android backup to the library. Nothing here is replaced: likes, saved
    /// albums and playlists join what's already saved, plays add to the stats and history,
    /// and a playlist already here under the same name with the same songs isn't added again.
    @discardableResult
    public func importAndroid(_ backup: AndroidBackup, calendar: Calendar = .current) -> AndroidImportSummary {
        var summary = AndroidImportSummary()

        let likedIds = Set(liked.map(\.id))
        let newLikes = backup.liked.filter { !likedIds.contains($0.id) }
        liked += newLikes
        summary.likedSongs = newLikes.count

        let now = Date()
        for album in backup.albums where !isSaved(album: album.id) {
            albums.insert(album, at: 0)
            savedDates[Self.savedKey(album: album.id)] = now
            summary.saved += 1
        }
        for playlist in backup.savedPlaylists where !isSaved(playlist: playlist.id) {
            playlists.insert(playlist, at: 0)
            savedDates[Self.savedKey(playlist: playlist.id)] = now
            summary.saved += 1
        }

        for playlist in backup.playlists {
            let ids = playlist.songs.map(\.id)
            guard !userPlaylists.contains(where: { $0.name == playlist.name && $0.songs.map(\.id) == ids }) else { continue }
            userPlaylists.append(UserPlaylist(name: playlist.name, songs: playlist.songs, created: playlist.created))
            summary.playlists += 1
        }
        userPlaylists.sort { $0.created > $1.created }

        let fresh = backup.plays.filter { play in androidPlaysImportedThrough.map { play.date > $0 } ?? true }
        for play in fresh {
            var stats = songStats[play.song.id] ?? SongStats(song: play.song, firstPlayed: play.date)
            stats.plays += 1
            stats.seconds += play.seconds
            stats.firstPlayed = min(stats.firstPlayed, play.date)
            stats.lastPlayed = max(stats.lastPlayed, play.date)
            songStats[play.song.id] = stats
            dailyListening[Self.dayKey(play.date, calendar: calendar), default: 0] += play.seconds
        }
        summary.plays = fresh.count
        if let newest = fresh.last?.date { androidPlaysImportedThrough = newest }

        // The dated history, newest first across both.
        let events = history + fresh.map { PlayEvent(song: $0.song, date: $0.date) }
        let sortedEvents = events.sorted { $0.date > $1.date }
        history = Array(sortedEvents.prefix(Self.historyLimit))

        // Recently played, newest first across both: each song where it was last played.
        var lastPlayed: [String: (Song, Date)] = [:]
        for song in recent { lastPlayed[song.id] = (song, songStats[song.id]?.lastPlayed ?? .distantPast) }
        for play in fresh where (lastPlayed[play.song.id]?.1 ?? .distantPast) < play.date {
            lastPlayed[play.song.id] = (lastPlayed[play.song.id]?.0 ?? play.song, play.date)
        }
        recent = lastPlayed.values.sorted { $0.1 > $1.1 }.prefix(Self.recentLimit).map(\.0)

        let known = Set(searches.map { $0.lowercased() })
        let newSearches = backup.searches.filter { !known.contains($0.lowercased()) }
        let searchesBefore = searches.count
        searches = Array((searches + newSearches).prefix(Self.searchLimit))
        summary.searches = searches.count - searchesBefore

        save()
        saveHistory()
        return summary
    }
}

/// A playlist made on this device.
public struct UserPlaylist: Identifiable, Hashable, Codable, Sendable {
    public let id: UUID
    public var name: String
    public var songs: [Song]
    public var created: Date
    public var modified: Date
    /// The listener's own words under the name; nil when they wrote none.
    public var summary: String?
    /// The listener chose a photo for it (kept at `Library.playlistCoverFile`); else it shows its mosaic.
    public var hasCover = false
    /// Bumped whenever the photo changes, so a cached image is never shown as the new one.
    public var coverVersion = 0

    public init(id: UUID = UUID(), name: String, songs: [Song] = [], created: Date = Date()) {
        self.id = id
        self.name = name
        self.songs = songs
        self.created = created
        modified = created
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        songs = try container.decode([Song].self, forKey: .songs)
        created = try container.decode(Date.self, forKey: .created)
        modified = try container.decodeIfPresent(Date.self, forKey: .modified) ?? created
        summary = try container.decodeIfPresent(String.self, forKey: .summary)
        hasCover = try container.decodeIfPresent(Bool.self, forKey: .hasCover) ?? false
        coverVersion = try container.decodeIfPresent(Int.self, forKey: .coverVersion) ?? 0
    }

    public var duration: TimeInterval { songs.compactMap(\.duration).reduce(0, +) }
}

/// How much one song has been played.
public struct SongStats: Hashable, Codable, Sendable {
    public var song: Song
    public var plays = 0
    public var seconds: TimeInterval = 0
    public var firstPlayed: Date
    public var lastPlayed: Date

    public init(song: Song, firstPlayed: Date) {
        self.song = song
        self.firstPlayed = firstPlayed
        lastPlayed = firstPlayed
    }
}

/// How far into a video the listener got.
public struct VideoProgress: Codable, Sendable, Hashable {
    public var position: TimeInterval
    public var duration: TimeInterval
    /// Which device it was last watched on, and when: so iCloud sync keeps where it was left last, and the
    /// shelf can say "Continue on iPad". Nil in what was kept before they were.
    public var device: String?
    public var updated: Date?

    public init(position: TimeInterval, duration: TimeInterval, device: String? = nil, updated: Date? = nil) {
        self.position = position
        self.duration = duration
        self.device = device
        self.updated = updated
    }

    public var fraction: Double { duration > 0 ? min(1, max(0, position / duration)) : 0 }

    /// Where the video starts again: here, unless it had barely begun or was all but over, when
    /// it starts from the top, as YouTube does.
    public var resumeAt: TimeInterval? {
        position >= 10 && position < duration - 20 && fraction < 0.95 ? position : nil
    }
}

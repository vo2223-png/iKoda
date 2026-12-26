import KodaCore
import SwiftUI
import TVServices

/// What the Apple TV app holds: its profiles (each with a library of its own, and a YouTube account
/// when the iPhone sent one), and the transcripts and summaries made here.
///
/// tvOS has no folder an app can keep for good, so the libraries live in Caches and the system may
/// clear them when space runs low. Transcripts and summaries can be made again; pairing again
/// brings the libraries back from the iPhone. A YouTube sign-in is kept in the Keychain, which the
/// system does not clear.
@MainActor
@Observable
final class TVModel {
    enum SummaryFailure: LocalizedError {
        case noProvider, noCaptions, empty

        var errorDescription: String? {
            switch self {
            case .noProvider: "Summaries need your own AI provider. Pair with your iPhone in Settings to bring its API key here."
            case .noCaptions: "This video has no captions to read."
            case .empty: "The model didn't write a summary for this video."
            }
        }
    }

    let music: YouTubeMusic
    let roster: ProfileRoster
    /// The active profile's library; switching profiles points it at another folder.
    let library: Library
    /// Where each video was left on this Apple TV: its own file, not the library's, so it stays here.
    private(set) var tvProgress: TVProgress
    /// Where the transcript index and AI keys live, shared by every profile.
    let directory: URL
    /// What was written, by video id.
    private(set) var digests: [String: VideoDigest] = [:]
    /// The cloud providers with a key saved (the keys sync through iCloud Keychain).
    private(set) var savedProviders: [AIProvider] = []
    private(set) var models: [AIProvider: [String]] = [:]
    private(set) var modelFailure: String?
    private(set) var loadingModels = false
    /// The profiles' PINs, and whether the app is waiting for the active one's.
    private(set) var locks = SecretStore.read(TVModel.locksAccount).flatMap { try? JSONDecoder().decode(ProfileLocks.self, from: $0) } ?? ProfileLocks()
    private(set) var isLocked = false
    /// The profile for whoever is visiting: it keeps no history. Nil until it is first chosen.
    private(set) var guestID: UUID? = UserDefaults.standard.string(forKey: "tv.guest").flatMap(UUID.init)
    /// The video on the whole screen, if any. Selecting a card plays it from where it was left.
    var playRequest: TVPlayRequest?
    /// The video whose page (summary, main points, transcript) is open, if any.
    var pageVideo: Video? { didSet { pageScreen = nil } }
    /// The transcript, channel or list open over that page.
    var pageScreen: TVPageScreen?

    /// A channel or playlist opened from Search. Over the tabs, as anything pushed there lies under the keyboard.
    var searchScreen: TVPageScreen?
    /// A channel asked for from the player, shown once the player has closed.
    var channelAfterPlayer: TVPageScreen?

    /// Over the video's page when there is one, otherwise over the tabs.
    func showChannelAfterPlayer() {
        guard let screen = channelAfterPlayer else { return }
        channelAfterPlayer = nil
        if pageVideo != nil { pageScreen = screen } else { searchScreen = screen }
    }

    /// What an iPhone lined up to play after what is on (`TVRemoteControl.swift`).
    var queue: [Video] = []
    /// What is on screen, for an iPhone asking; counted up when it asks for the next one.
    var nowPlaying: (video: Video, control: TVPlayerControl)?
    var skipsToNext = 0
    var tab = TVTab.home
    var tabsRevision = 0
    /// Words typed on the iPhone for Search, taken by the Search screen.
    var typedSearch: String?

    /// What is on top, which is where the player has to open from.
    enum Layer { case tabs, search, page, pageScreen }
    /// What a video's page opens over.
    var baseLayer: Layer { searchScreen == nil ? .tabs : .search }
    var topLayer: Layer { pageVideo == nil ? baseLayer : pageScreen == nil ? .page : .pageScreen }
    /// The secrets of the iPhones paired with this Apple TV, which let them start a video here (`TVLink`).
    private(set) var links: [Data] = TVModel.loadLinks()
    /// The videos a summary is being written for, so a card or page can show it and not start a second.
    private(set) var summarizing: Set<String> = []
    /// Why a summary started from a card failed; shown once, then cleared.
    var summaryNotice: SummaryNotice?

    struct SummaryNotice: Identifiable {
        let id = UUID()
        let title: String
        let message: String
    }

    /// Read the active profile's summaries again, after a sync wrote them.
    func reloadDigests() {
        let folder = profileFolder
        Task { digests = await Task.detached { VideoDigestStore.load(in: folder) }.value }
    }

    var providerChoice: AIProvider? {
        didSet { defaults.set(providerChoice?.rawValue, forKey: "tv.provider") }
    }
    var detail: DigestDetail {
        didSet { defaults.set(detail.rawValue, forKey: "tv.detail") }
    }
    /// Whether the player jumps over sponsored parts; `skipsSponsors` is about summaries and Skim.
    var jumpsOverSponsors: Bool {
        didSet { defaults.set(jumpsOverSponsors, forKey: "tv.jumpsOverSponsors") }
    }
    var skipsSponsors: Bool {
        didSet { defaults.set(skipsSponsors, forKey: "tv.skipsSponsors") }
    }
    /// Whether the video YouTube would play next starts by itself when one ends.
    var autoplaysVideos: Bool {
        didSet { defaults.set(autoplaysVideos, forKey: "tv.autoplay") }
    }
    /// The player's speed, kept from one video to the next until the app closes.
    var playbackSpeed: Float = 1
    var pageTheme: TVPageTheme {
        didSet { defaults.set(pageTheme.rawValue, forKey: "tv.theme") }
    }
    var accent: TVAccent {
        didSet { defaults.set(accent.rawValue, forKey: "tv.accent") }
    }
    /// What the smart lists are asked of.
    let readVideos = ReadVideos()
    /// The latest uploads of the favorite channels, for Home and the Top Shelf.
    private(set) var newFromFavorites: [Video] = []
    private(set) var chosenModels: [AIProvider: String] = [:]
    /// Videos from channels the profile's account doesn't subscribe to stay out of the history.
    var recordsOnlySubscribed: Bool {
        didSet { defaults.set(recordsOnlySubscribed, forKey: "tv.subscribedOnly") }
    }
    /// The listener's own say for a video, by id (true keeps it out), for as long as the app runs.
    private(set) var historyChoices: [String: Bool] = [:]
    /// The subscriptions of the profile they were read for.
    var subscriptions: (profile: UUID, channels: [ChannelRef])?
    /// What the active profile did on its account from here (`TVAccountActions.swift`).
    var accountChanges = TVAccountChanges()
    /// Videos this run added to the history, so keeping one out afterwards takes it back.
    @ObservationIgnored private var addedToHistory: Set<String> = []
    /// Whether this Apple TV keeps the active profile level with the listener's other devices through
    /// CloudKit (`TVSync.swift`).
    var syncsWithICloud: Bool {
        didSet {
            defaults.set(syncsWithICloud, forKey: "tv.syncsWithICloud")
            if syncsWithICloud { startSync() } else { stopSync() }
        }
    }
    var syncStatus = "Waiting to sync."
    /// Merges the library with the other devices' files, as it does through iCloud Drive on the iPhone.
    @ObservationIgnored let librarySync: LibrarySync
    @ObservationIgnored var syncLoop: Task<Void, Never>?
    @ObservationIgnored var isSyncing = false

    @ObservationIgnored private let keychain: AccountKeychain
    @ObservationIgnored private let keys: AIKeyStore
    @ObservationIgnored private let cloud = AICloud()
    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private var streams: [String: VideoStream] = [:]
    @ObservationIgnored private var transcripts: [String: Transcript] = [:]

    init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let folder = caches.appendingPathComponent("Koda", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        directory = folder
        keychain = AccountKeychain(directory: folder)
        music = YouTubeMusic(accounts: AccountSessions(store: keychain))
        let people = ProfileRoster(root: folder)
        roster = people
        let first = people.folder(for: people.activeID)
        // Summaries used to be kept beside the transcripts; they belong to the profile.
        let beside = VideoDigestStore.load(in: folder)
        if !beside.isEmpty, VideoDigestStore.load(in: first).isEmpty {
            VideoDigestStore.save(beside, in: first)
            VideoDigestStore.clear(in: folder)
        }
        // The play history was kept beside the library too, and the roster moved only the library.
        let oldHistory = folder.appending(path: "history.json"), newHistory = first.appending(path: "history.json")
        if FileManager.default.fileExists(atPath: oldHistory.path), !FileManager.default.fileExists(atPath: newHistory.path) {
            try? FileManager.default.moveItem(at: oldHistory, to: newHistory)
        }
        library = Library(directory: first)
        library.deviceName = Self.deviceName
        tvProgress = TVProgress.load(in: first, carryingOver: library.videoProgress)
        librarySync = LibrarySync(library: library, deviceID: Self.syncDevice)
        syncsWithICloud = UserDefaults.standard.bool(forKey: "tv.syncsWithICloud")
        keys = AIKeyStore(directory: folder)
        providerChoice = defaults.string(forKey: "tv.provider").flatMap(AIProvider.init(rawValue:))
        detail = defaults.string(forKey: "tv.detail").flatMap(DigestDetail.init(rawValue:)) ?? .standard
        skipsSponsors = defaults.object(forKey: "tv.skipsSponsors") as? Bool ?? true
        jumpsOverSponsors = defaults.object(forKey: "tv.jumpsOverSponsors") as? Bool ?? true
        autoplaysVideos = defaults.object(forKey: "tv.autoplay") as? Bool ?? true
        pageTheme = defaults.string(forKey: "tv.theme").flatMap(TVPageTheme.init(rawValue:)) ?? .softUmber
        accent = defaults.string(forKey: "tv.accent").flatMap(TVAccent.init(rawValue:)) ?? .cream
        recordsOnlySubscribed = defaults.object(forKey: "tv.subscribedOnly") as? Bool ?? true
        for provider in AIProvider.allCases where provider.isCloud {
            if let name = defaults.string(forKey: "tv.model." + provider.rawValue) { chosenModels[provider] = name }
        }
        refreshProviders()
        Task { digests = await Task.detached { VideoDigestStore.load(in: first) }.value }
        let active = roster.active
        isLocked = locks.isLocked(active.id)
        Task { await activateSession(for: active) }
        if syncsWithICloud { startSync() }
        let verdicts = music.accounts.verdicts
        Task { [weak self] in
            for await verdict in verdicts { self?.apply(verdict) }
        }
    }

    // MARK: Profiles

    var activeProfile: KodaProfile { roster.active }

    /// Whether the active profile has a YouTube account that works: Subscriptions, Watch Later and
    /// the account's Home need it.
    var hasAccount: Bool { roster.active.isSignedIn && !roster.active.isExpired }

    var profileFolder: URL { roster.folder(for: roster.activeID) }

    // MARK: Locks and the guest

    private static let locksAccount = "tv-profile-locks"

    var isGuest: Bool { roster.activeID == guestID }

    /// The listener's own profiles; the guest's is offered on its own.
    var listedProfiles: [KodaProfile] { roster.profiles.filter { $0.id != guestID } }

    private func keepLocks() {
        if let data = try? JSONEncoder().encode(locks) { SecretStore.write(data, account: Self.locksAccount) }
    }

    func setLock(_ pin: String, for id: UUID) {
        locks.set(pin, for: id)
        keepLocks()
    }

    func removeLock(_ id: UUID) {
        locks.remove(id)
        keepLocks()
    }

    /// Locks the app again when it is left, if the profile in use has a PIN.
    func lockIfNeeded() {
        guard locks.isLocked(roster.activeID) else { return }
        isLocked = true
        playRequest = nil
        pageVideo = nil
        searchScreen = nil
        // The home screen shows the Top Shelf to anyone, so a locked profile's videos don't stay there.
        TopShelfFeed(items: []).write()
        TVTopShelfContentProvider.topShelfContentDidChange()
    }

    /// Past the lock screen, into the profile whose PIN was given or that has none.
    func unlock(into id: UUID) {
        switchProfile(to: id)
        isLocked = false
    }

    func unlockAsGuest() {
        becomeGuest()
        isLocked = false
    }

    /// Switches to the guest's profile, emptied of the last visit.
    func becomeGuest() {
        guard !isGuest else { return }
        if let guestID, roster.profile(guestID) != nil {
            try? FileManager.default.removeItem(at: roster.folder(for: guestID))
        } else {
            guestID = roster.addDeviceProfile(named: "Guest").id
            defaults.set(guestID?.uuidString, forKey: "tv.guest")
        }
        if let guestID { switchProfile(to: guestID) }
    }

    /// Make another profile the active one: its library, summaries and account replace this one's.
    func switchProfile(to id: UUID) {
        guard id != roster.activeID, let profile = roster.profile(id) else { return }
        let leaving = roster.active
        library.open(directory: roster.folder(for: id))
        tvProgress = TVProgress.load(in: roster.folder(for: id), carryingOver: library.videoProgress)
        digests = VideoDigestStore.load(in: roster.folder(for: id))
        roster.setActive(id)
        accountChanges = TVAccountChanges()
        newFromFavorites = []
        streams = [:]
        if syncsWithICloud { Task { await syncOnce() } }
        Task {
            await activateSession(for: profile)
            if leaving.isSignedIn || profile.isSignedIn { await music.renewVisitorIdentity() }
        }
    }

    /// Let the account go from this Apple TV: its sign-in is deleted here and the profile keeps its
    /// library. The session itself ends at Google when the listener signs out on the iPhone.
    func signOut(_ id: UUID) {
        keychain.delete(id)
        roster.signOut(id)
        Task { await music.accounts.forget(id) }
        if roster.activeID == id { Task { await music.accounts.deactivate(); await music.renewVisitorIdentity() } }
    }

    /// Take a profile off this Apple TV with what it holds. The last one stays.
    func remove(_ id: UUID) {
        guard roster.delete(id, switchTo: { switchProfile(to: $0) }) else { return }
        removeLock(id)
        keychain.delete(id)
        Task { await music.accounts.forget(id) }
    }

    /// Sign requests as `profile`'s account, or signed out for one without. A session the Keychain
    /// doesn't have marks the profile as needing a new pairing.
    private func activateSession(for profile: KodaProfile) async {
        guard profile.isSignedIn else {
            await music.accounts.deactivate()
            return
        }
        switch keychain.read(profile.id) {
        case .found(let cookies):
            await music.accounts.activate(AccountSession(profileID: profile.id, cookies: cookies))
        case .missing:
            await music.accounts.deactivate()
            roster.update(profile.id) { $0.isExpired = true }
        case .unreadable:
            await music.accounts.deactivate()
        }
    }

    /// YouTube's word on a session: expired once it answers as signed out, fine again if it later doesn't.
    private func apply(_ verdict: AccountVerdict) {
        guard roster.profile(verdict.profileID)?.isSignedIn == true else { return }
        roster.update(verdict.profileID) { $0.isExpired = !verdict.signedIn }
    }

    // MARK: Watching

    /// How far a video got, 0...1, when it was watched here far enough to show a bar.
    func fraction(of video: Video) -> Double? {
        guard let progress = tvProgress[video.id], progress.duration > 0, progress.position > 5 else { return nil }
        return min(1, progress.position / progress.duration)
    }

    /// Where a video starts again: nowhere near the start or the end.
    func resumePoint(of video: Video) -> TimeInterval? {
        guard let progress = tvProgress[video.id], progress.position > 30, progress.position < progress.duration - 30 else { return nil }
        return progress.position
    }

    func stream(for videoId: String) async throws -> VideoStream {
        if let kept = streams[videoId], kept.expiresAt.map({ $0.timeIntervalSinceNow > 600 }) ?? true { return kept }
        let stream = try await music.videoStream(videoId)
        streams[videoId] = stream
        return stream
    }

    // MARK: Favorites

    /// Reads the favorite channels' latest uploads. YouTube dates them only in words, so they are dealt
    /// out in turn, each channel's newest first, rather than sorted.
    func loadNewFromFavorites() async {
        let profile = roster.activeID
        let channels = Array(library.favoriteChannels.prefix(8))
        let music = music
        let uploads = await withTaskGroup(of: (Int, [Video]).self) { group in
            for (index, id) in channels.enumerated() {
                group.addTask { (index, Array(((try? await music.channel(id).videos.videos) ?? []).prefix(4))) }
            }
            var found = [[Video]](repeating: [], count: channels.count)
            for await (index, videos) in group { found[index] = videos }
            return found
        }
        guard !Task.isCancelled, roster.activeID == profile else { return }
        newFromFavorites = Video.dealt(uploads)
    }

    // MARK: Paired iPhone

    /// What an iPhone handed over: each profile it sent is added here, or brought up to date where this
    /// Apple TV already has it (the same id). Libraries are added to, summaries are kept where this
    /// Apple TV has none newer, and the AI keys are saved. A YouTube sign-in is saved only for a
    /// profile that came with one. Nothing here is removed.
    @discardableResult
    func receive(_ bundle: PairingBundle) -> Bool {
        guard bundle.format == 2, !bundle.profiles.isEmpty else { return false }
        // An untouched first profile is replaced by what the iPhone sent, rather than left beside it.
        // A pairing, done in person, is also how a forgotten PIN is cleared; the updates that follow carry no link.
        if bundle.link != nil {
            for paired in bundle.profiles { removeLock(paired.profile.id) }
        }
        let untouched = roster.profiles.count == 1 && !isGuest && !roster.active.isSignedIn && library.watched.isEmpty
            && library.savedMoments.isEmpty && tvProgress.positions.isEmpty && digests.isEmpty
        let replaced = untouched ? roster.active.id : nil
        var restart: KodaProfile?
        for paired in bundle.profiles {
            let id = paired.profile.id
            let profile = PairingBundle.incoming(paired, existing: roster.profile(id))
            roster.adopt(profile)
            let folder = roster.folder(for: id)
            if id == roster.activeID {
                guard library.merge(pairedData: paired.library) else { return false }
                digests = PairingBundle.merging(digests, with: paired.digests)
                let kept = digests
                Task.detached { VideoDigestStore.save(kept, in: folder) }
            } else {
                let other = Library(directory: folder)
                guard other.merge(pairedData: paired.library) else { return false }
                let merged = PairingBundle.merging(VideoDigestStore.load(in: folder), with: paired.digests)
                Task.detached { VideoDigestStore.save(merged, in: folder) }
            }
            if let archive = paired.archive {
                Task.detached {
                    var kept = HistoryArchive.load(from: folder)
                    kept.merge(archive.entries)
                    try? kept.save(to: folder)
                }
            }
            if let cookies = paired.cookies {
                keychain.save(cookies, for: id)
                Task { await music.accounts.forget(id) }
                if id == roster.activeID { restart = roster.profile(id) }
            }
        }
        if let replaced, let first = bundle.profiles.first?.profile.id, replaced != first {
            switchProfile(to: first)
            roster.delete(replaced) { _ in }
        }
        if let restart { Task { await activateSession(for: restart); await music.renewVisitorIdentity() } }
        for (provider, key) in bundle.keys where provider.isCloud && !key.isEmpty { keys.save(key, for: provider) }
        for (provider, name) in bundle.models where chosenModels[provider] == nil && !name.isEmpty { chooseModel(name, for: provider) }
        refreshProviders()
        if let link = bundle.link {
            links = TVLink.adding(link, to: links)
            if let data = try? JSONEncoder().encode(links) { SecretStore.write(data, account: Self.linksAccount) }
        }
        return true
    }

    private static let linksAccount = "tv-links"

    private static func loadLinks() -> [Data] {
        SecretStore.read(linksAccount).flatMap { try? JSONDecoder().decode([Data].self, from: $0) } ?? []
    }

    // MARK: Starting a video from outside

    /// Starts a video an iPhone sent, or a Top Shelf card named, from where it says.
    func play(_ video: Video, from start: TimeInterval, keptOut: Bool? = nil) {
        if let keptOut { setKeptOut(keptOut, video) }
        playRequest = TVPlayRequest(video: video, start: start)
    }

    /// A `kodatv://play` link from a Top Shelf card.
    func open(_ url: URL) {
        guard let link = TopShelfFeed.parse(url) else { return }
        play(library.watched.first { $0.id == link.videoID } ?? Video(id: link.videoID, title: ""), from: link.start)
    }

    /// Leaves the unfinished videos where the Top Shelf extension can show them on the home screen.
    func publishTopShelf() {
        // A guest's home screen keeps what was there, unless a lock emptied it.
        guard !isGuest else { return }
        let items = library.watched.compactMap { video -> TopShelfFeed.Item? in
            guard let start = resumePoint(of: video), let fraction = fraction(of: video) else { return nil }
            return TopShelfFeed.Item(id: video.id, title: video.title, channel: video.channel?.name, image: video.thumbnailURL, start: start, fraction: fraction)
        }
        let fresh = library.offerable(newFromFavorites).prefix(8).map { video in
            TopShelfFeed.Item(id: video.id, title: video.title, channel: video.channel?.name, image: video.thumbnailURL, start: 0, fraction: 0)
        }
        // The home screen is anyone's to see, so a locked profile puts nothing on it.
        let feed = locks.isLocked(roster.activeID) ? TopShelfFeed(items: []) : TopShelfFeed(items: Array(items.prefix(12)), fresh: Array(fresh))
        feed.write()
        TVTopShelfContentProvider.topShelfContentDidChange()
    }

    // MARK: Watch history

    /// Whether playing `video` leaves no trace in the history.
    func isKeptOut(_ video: Video) -> Bool {
        if isGuest { return true }
        if let choice = historyChoices[video.id] { return choice }
        guard recordsOnlySubscribed else { return false }
        // Without the subscription list nothing is known to be subscribed, so the default keeps the video out.
        guard let subscriptions, subscriptions.profile == roster.activeID else { return true }
        return !HistoryRule.records(video, subscribed: subscriptions.channels, watched: library.watched)
    }

    /// Keeping a video out takes back an entry this run made for it; one that was there before stays.
    func setKeptOut(_ keeps: Bool, _ video: Video) {
        historyChoices[video.id] = keeps
        if keeps {
            if addedToHistory.remove(video.id) != nil { library.forgetWatch(video.id) }
        } else {
            addToHistory(video)
        }
        touch()
    }

    /// Files a video that started playing, unless it is kept out.
    func startedWatching(_ video: Video) async {
        if recordsOnlySubscribed { await loadSubscriptions() }
        guard !isKeptOut(video) else { return }
        addToHistory(video)
        touch()
    }

    private func addToHistory(_ video: Video) {
        if !library.watched.contains(where: { $0.id == video.id }) { addedToHistory.insert(video.id) }
        library.recordWatch(video)
    }

    /// The signed-in profile's channels, once per profile; signed out or unread, everything is recorded.
    func loadSubscriptions() async {
        let profile = roster.active
        guard profile.isSignedIn, !profile.isExpired, subscriptions?.profile != profile.id,
              let channels = try? await music.subscribedChannels(), roster.activeID == profile.id else { return }
        subscriptions = (profile.id, channels)
    }

    // MARK: Transcripts

    /// The video's captions as a transcript, kept for searching and summarizing; nil when it has none.
    func transcript(of video: Video) async throws -> Transcript? {
        if let kept = transcripts[video.id] { return kept }
        // One read before, here or on another device, is not asked of YouTube again.
        let folder = directory
        let known = await Task.detached { TranscriptIndex.passages(of: video.id, in: folder) }.value
        if let known {
            guard let transcript = Transcript(kept: known) else { return nil }
            transcripts[video.id] = transcript
            return transcript
        }
        return try await fetchTranscript(of: video)
    }

    /// The transcript to read along with: YouTube's own, whose words are timed one by one, which a
    /// kept copy isn't. The kept copy serves when YouTube can't be asked.
    func liveTranscript(of video: Video) async throws -> Transcript? {
        if let held = transcripts[video.id], held.isWordTimed { return held }
        do {
            return try await fetchTranscript(of: video)
        } catch {
            if let kept = try? await transcript(of: video) { return kept }
            throw error
        }
    }

    /// The transcript in one of the video's other caption languages, for reading only: the index keeps
    /// the preferred one.
    func transcript(of track: CaptionTrack) async throws -> Transcript { try await music.transcript(track) }

    private func fetchTranscript(of video: Video) async throws -> Transcript? {
        let stream = try await stream(for: video.id)
        guard let track = CaptionTrack.preferred(in: stream.captionTracks, languages: Locale.preferredLanguages) else { return nil }
        let transcript = try await music.transcript(track)
        transcripts[video.id] = transcript
        // A video kept out of history leaves no transcript behind to be searched or synced.
        if !isKeptOut(video) {
            let indexed = IndexedTranscript(video: video, transcript: transcript), folder = directory
            Task.detached { TranscriptIndex.save(indexed, in: folder) }
        }
        return transcript
    }

    // MARK: What the phone hears back

    /// What the videos this Apple TV plays call it, so the iPhone can say "Continue on Apple TV".
    static let deviceName = "Apple TV"

    /// When something a paired iPhone would want last changed here: a video played, a moment saved, a
    /// summary written. Kept, so it survives the app being closed.
    var changedAt: Date { defaults.object(forKey: "tv.changedAt") as? Date ?? .distantPast }

    func touch() { defaults.set(Date(), forKey: "tv.changedAt") }

    /// Where a video was left on this Apple TV, saved in the active profile's own file.
    func recordProgress(_ video: Video, position: TimeInterval, duration: TimeInterval) {
        tvProgress.set(position, of: duration, for: video.id)
        tvProgress.save(in: profileFolder)
    }

    /// What was done here after `since`, profile by profile, for the iPhone that asks: where videos were
    /// left, moments saved, summaries written. Only profiles with news are listed.
    func returned(since: Date?) async -> [TVLink.ReturnedProfile] {
        let cutoff = since ?? .distantPast
        var news: [TVLink.ReturnedProfile] = []
        for profile in listedProfiles {
            let folder = roster.folder(for: profile.id)
            let isActive = profile.id == roster.activeID
            let source = isActive ? library : Library(directory: folder)
            let written = isActive ? digests : await Task.detached { VideoDigestStore.load(in: folder) }.value
            let fresh = written.filter { $0.value.made > cutoff }
            let positions = isActive ? tvProgress : TVProgress.load(in: folder, carryingOver: source.videoProgress)
            let data = source.returnData(device: Self.deviceName, since: cutoff, played: positions.played(since: cutoff))
            guard data != nil || !fresh.isEmpty else { continue }
            news.append(TVLink.ReturnedProfile(id: profile.id, library: data, digests: fresh))
        }
        return news
    }

    // MARK: Summaries

    var activeProvider: AIProvider? {
        if let choice = providerChoice, savedProviders.contains(choice) { return choice }
        return savedProviders.first
    }

    func refreshProviders() {
        savedProviders = AIProvider.allCases.filter { $0.isCloud && keys.read($0) != .missing }
    }

    func chooseModel(_ name: String, for provider: AIProvider) {
        chosenModels[provider] = name
        defaults.set(name, forKey: "tv.model." + provider.rawValue)
    }

    func loadModels(for provider: AIProvider) async {
        guard case .found(let key) = keys.read(provider), !loadingModels else { return }
        loadingModels = true
        defer { loadingModels = false }
        do {
            models[provider] = try await cloud.models(provider, key: key)
            modelFailure = nil
        } catch is CancellationError {
        } catch {
            modelFailure = error.localizedDescription
        }
    }

    /// The model that writes summaries and comment insights: the chosen provider with its paired key.
    func makeReader() throws -> CloudReader {
        guard let provider = activeProvider else { throw SummaryFailure.noProvider }
        guard case .found(let key) = keys.read(provider) else { throw AIError.missingKey(provider) }
        guard let model = chosenModels[provider], !model.isEmpty else { throw AIError.noModel(provider) }
        return CloudReader(provider: provider, model: model, key: key, cloud: cloud)
    }

    /// Something the active profile's account does or is asked. Nil signed out, or when YouTube refuses
    /// it; an answer of "signed out" marks the sign-in as ended.
    func asAccount<T: Sendable>(_ write: @escaping @Sendable (YouTubeMusic) async throws -> T) async -> T? {
        let profile = roster.active
        // Requests are signed as the session that is active, which follows a change of profile a moment later.
        guard profile.isSignedIn, !profile.isExpired, await music.accounts.active?.profileID == profile.id else { return nil }
        do {
            return try await write(music)
        } catch MusicError.signedOut {
            roster.update(profile.id) { $0.isExpired = true }
            return nil
        } catch {
            return nil
        }
    }

    /// Starts a summary without waiting, for a card's menu; a failure is reported in `summaryNotice`.
    func summarizeInBackground(_ video: Video) {
        guard !summarizing.contains(video.id) else { return }
        Task {
            do {
                try await summarize(video)
            } catch is CancellationError {
            } catch {
                summaryNotice = SummaryNotice(title: video.title, message: error.localizedDescription)
            }
        }
    }

    /// Writes the video's summary, topic and main points from its transcript and keeps them. It is
    /// kept with the profile it was asked for in, even if another profile is chosen meanwhile.
    func summarize(_ video: Video) async throws {
        let reader = try makeReader()
        guard !summarizing.contains(video.id) else { return }
        summarizing.insert(video.id)
        defer { summarizing.remove(video.id) }
        let askedIn = roster.activeID
        let folder = profileFolder
        guard let transcript = try await transcript(of: video) else { throw SummaryFailure.noCaptions }
        let passages = transcript.paragraphs.map { IndexedTranscript.Passage(start: $0.start, text: $0.text) }
        let skipped = skipsSponsors ? await Self.sponsorTimes(of: video.id) : []
        guard let digest = try await VideoDigester.digest(of: video, passages: passages, reader: reader,
                                                          detail: detail, skipping: skipped) else { throw SummaryFailure.empty }
        touch()
        if roster.activeID == askedIn {
            digests[video.id] = digest
            let kept = digests
            await Task.detached { VideoDigestStore.save(kept, in: folder) }.value
        } else {
            await Task.detached {
                var others = VideoDigestStore.load(in: folder)
                others[video.id] = digest
                VideoDigestStore.save(others, in: folder)
            }.value
        }
    }

    /// The videos transcripts were read of, and those watched: what smart lists and Insights count. The
    /// index lies beside the profiles here, not in each one's folder.
    func reloadReadVideos() async { await readVideos.reload(library: library, transcripts: directory) }

    /// The videos with a summary kept here.
    func summarizedVideos() async -> [Video] {
        let folder = directory
        let ids = Set(digests.keys)
        return await Task.detached {
            TranscriptIndex.kept(in: folder).map(\.video).filter { ids.contains($0.id) }
        }.value
    }

    static func sponsorTimes(of videoId: String) async -> [ClosedRange<TimeInterval>] {
        await SponsorBlock.segments(for: videoId)
            .filter { SponsorSegment.Category.skipped.contains($0.category) && $0.end >= $0.start }
            .map { $0.start...$0.end }
    }
}

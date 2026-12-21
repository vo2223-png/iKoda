import KodaCore
import SwiftUI

/// The listener's preferences, each saved the moment it changes.
@MainActor
@Observable
final class AppSettings {
    enum Theme: String, CaseIterable, Identifiable {
        case system, light, dark, beige, lightGrey, charcoal
        /// Four warmer charcoals, for a page that leans brown, not blue.
        case warmGraphite, softUmber, cocoa, emberAsh

        var id: Self { self }
        var title: String {
            switch self {
            case .system: "Automatic"
            case .light: "Light"
            case .dark: "Dark"
            case .beige: "Beige"
            case .lightGrey: "Light Grey"
            case .charcoal: "Charcoal"
            case .warmGraphite: "Warm Graphite"
            case .softUmber: "Soft Umber"
            case .cocoa: "Cocoa"
            case .emberAsh: "Ember Ash"
            }
        }
        var colorScheme: ColorScheme? {
            switch self {
            case .system: nil
            case .light, .beige, .lightGrey: .light
            case .dark, .charcoal, .warmGraphite, .softUmber, .cocoa, .emberAsh: .dark
            }
        }
        /// The page colour of a tinted theme; the others use the system's own.
        var surface: Color? {
            switch self {
            case .beige: Color(red: 0.957, green: 0.933, blue: 0.882)
            case .lightGrey: Color(red: 0.914, green: 0.914, blue: 0.925)
            case .charcoal: Color(red: 0.118, green: 0.122, blue: 0.133)
            case .warmGraphite: Color(red: 0.129, green: 0.122, blue: 0.118)  // #211F1E
            case .softUmber: Color(red: 0.141, green: 0.122, blue: 0.106)     // #241F1B
            case .cocoa: Color(red: 0.165, green: 0.141, blue: 0.125)         // #2A2420
            case .emberAsh: Color(red: 0.122, green: 0.106, blue: 0.098)      // #1F1B19
            case .system, .light, .dark: nil
            }
        }
    }

    /// The colour of buttons, links, selections and highlights. Standard is Koda's own blue-violet;
    /// the next seven are the system's. The rest are a palette of soft naturals: each keeps its
    /// own shade where it reads, and a deeper (or, for the two darkest, lighter) shade of the same
    /// hue where it would otherwise fade into the page, so a button never disappears.
    enum Accent: String, CaseIterable, Identifiable {
        case standard, blue, purple, pink, red, orange, green, teal
        case sapphire, arctic, lace, bubblegum, balletSlipper, sage, pistachio, spruce, peacock

        var id: Self { self }
        var title: String {
            switch self {
            case .balletSlipper: "Ballet Slipper"
            default: rawValue.capitalized
            }
        }
        /// `nil` leaves the app's own accent colour in place.
        var color: Color? {
            switch self {
            case .standard: nil
            case .blue: .blue
            case .purple: .purple
            case .pink: .pink
            case .red: .red
            case .orange: .orange
            case .green: .green
            case .teal: .teal
            case .sapphire: .adaptive(light: "3F7F7A", dark: "72B0AB")
            case .arctic: .adaptive(light: "4F8A88", dark: "BCDDDC")
            case .lace: .adaptive(light: "B07A2E", dark: "FFEDD1")
            case .bubblegum: .adaptive(light: "C9604A", dark: "FDC1B4")
            case .balletSlipper: .adaptive(light: "D9573A", dark: "FE9179")
            case .sage: .adaptive(light: "8C7536", dark: "CFB97E")
            case .pistachio: .adaptive(light: "85702A", dark: "B89D47")
            case .spruce: .adaptive(light: "355E58", dark: "6FA39B")
            case .peacock: .adaptive(light: "053229", dark: "3E9C86")
            }
        }
        /// Swatches pale enough in dark mode that a white check mark would vanish on them.
        var isPaleInDark: Bool { [.arctic, .lace, .bubblegum].contains(self) }
    }

    enum LyricsSize: String, CaseIterable, Identifiable {
        case small, standard, large

        var id: Self { self }
        var title: String {
            switch self {
            case .small: "Small"
            case .standard: "Default"
            case .large: "Large"
            }
        }
        /// Point size of a sung line; backing vocals are drawn at 70% of it.
        var fontSize: CGFloat {
            switch self {
            case .small: 25
            case .standard: 30
            case .large: 35
            }
        }
    }

    /// The most the songs kept from listening may take; downloads don't count.
    enum CacheLimit: Int64, CaseIterable, Identifiable {
        case small = 500_000_000
        case standard = 1_000_000_000
        case large = 2_000_000_000
        case huge = 5_000_000_000

        var id: Self { self }
        var title: String { rawValue.formatted(.byteCount(style: .file)) }
    }

    /// How far the skip buttons jump. Each has an SF Symbol drawing its number.
    enum SkipInterval: Int, CaseIterable, Identifiable {
        case five = 5, ten = 10, fifteen = 15, thirty = 30

        var id: Self { self }
        var seconds: TimeInterval { TimeInterval(rawValue) }
        var title: String { "\(rawValue) Seconds" }
        var backSymbol: String { "gobackward.\(rawValue)" }
        var forwardSymbol: String { "goforward.\(rawValue)" }
    }

    /// Songs or videos: which the app is showing. Each has its own tabs (iPhone) and sidebar (Mac).
    enum Mode: String, CaseIterable, Identifiable {
        case music, video
        var id: Self { self }
        var title: String { self == .music ? "Music" : "Video" }
        var systemImage: String { self == .music ? "music.note" : "play.rectangle.fill" }
    }

    /// Album covers that move in Now Playing and on the Lock Screen, as Music's Animated Art.
    enum AnimatedArt: String, CaseIterable, Identifiable {
        case on, wifiOnly, off

        var id: Self { self }
        var title: String {
            switch self {
            case .on: "On"
            case .wifiOnly: "Wi\u{2011}Fi Only"
            case .off: "Off"
            }
        }
        /// Loops already kept play whatever the network; this is only about fetching new ones.
        var allowsCellular: Bool { self == .on }
    }

    /// What shows under each line of lyrics in another language or script, as Music's
    /// Translation and Pronunciation.
    enum LyricsExtra: String, CaseIterable, Identifiable {
        case off, translation, pronunciation

        var id: Self { self }
        var title: String {
            switch self {
            case .off: "Off"
            case .translation: "Translation"
            case .pronunciation: "Pronunciation"
            }
        }
        var systemImage: String {
            switch self {
            case .off: "text.bubble"
            case .translation: "translate"
            case .pronunciation: "character.phonetic"
            }
        }
    }

    private let defaults = UserDefaults.standard

    var theme: Theme { didSet { defaults.set(theme.rawValue, forKey: Keys.theme) } }
    var accent: Accent { didSet { defaults.set(accent.rawValue, forKey: Keys.accent) } }
    /// The cover's colours drift behind Now Playing; off, they hold still.
    var animatesPlayerBackground: Bool { didSet { defaults.set(animatesPlayerBackground, forKey: Keys.animatedBackground) } }
    var animatedArt: AnimatedArt { didSet { defaults.set(animatedArt.rawValue, forKey: Keys.animatedArt) } }
    var appIcon: AppIcon {
        didSet {
            defaults.set(appIcon.rawValue, forKey: Keys.appIcon)
            appIcon.apply()
        }
    }
    /// Snow over the app from 1 December to 6 January, settling on cards and the player.
    /// On by default; outside the season it does nothing and Settings doesn't show it.
    var festiveSnow: Bool { didSet { defaults.set(festiveSnow, forKey: Keys.festiveSnow) } }
    /// Holiday lights in season: a garland across the top of Home and a row along the player
    /// bar, in the playing song's colours, flashing on its beat. On by default.
    var festiveLights: Bool { didSet { defaults.set(festiveLights, forKey: Keys.festiveLights) } }
    /// Christmas on Home and Radio in season: YouTube Music's holiday playlists, the listener's
    /// artists' Christmas songs, a Christmas station and the present. On by default.
    var festiveMusic: Bool { didSet { defaults.set(festiveMusic, forKey: Keys.festiveMusic) } }
    /// The Christmas year whose icon question is settled (0: none): Koda put its Christmas icon on
    /// by itself that season, or decided not to (`FestiveIconAuto`).
    var festiveIconYear: Int { didSet { defaults.set(festiveIconYear, forKey: Keys.festiveIconYear) } }
    /// The Christmas icon showing was put on by Koda, so Koda takes it off after the season. A
    /// choice in the App Icon picker clears it: that icon is the listener's to keep.
    var festiveIconAuto: Bool { didSet { defaults.set(festiveIconAuto, forKey: Keys.festiveIconAuto) } }
    /// The year whose present has been opened (0: none), so it stays open once it is.
    var presentOpenedYear: Int { didSet { defaults.set(presentOpenedYear, forKey: Keys.presentOpened) } }
    /// SponsorBlock: skip sponsor, self-promotion and subscribe-reminder parts of videos. Off by
    /// default: it asks an outside service (with only a hash prefix of the video's id).
    var skipsSponsors: Bool { didSet { defaults.set(skipsSponsors, forKey: Keys.sponsorBlock) } }
    /// Return YouTube Dislike's estimate beside the dislike button. Off by default: it sends
    /// the video's id to an outside service.
    var showsDislikes: Bool { didSet { defaults.set(showsDislikes, forKey: Keys.dislikes) } }
    /// Downloaded videos are also added to Photos as they finish (iPhone; asks for access as it's turned on).
    var savesVideosToPhotos: Bool { didSet { defaults.set(savesVideosToPhotos, forKey: Keys.videosToPhotos) } }
    /// How wide a Mac page grows in a wide window before it centres.
    var pageWidth: PageWidth { didSet { defaults.set(pageWidth.rawValue, forKey: Keys.pageWidth) } }
    /// A video thumbnail plays muted while the pointer rests on it (Mac), as YouTube's do.
    var previewsVideosOnHover: Bool { didSet { defaults.set(previewsVideosOnHover, forKey: Keys.videoHoverPreview) } }
    /// Your Mix at the top of Home; off, it isn't made at all, so it costs no requests.
    var showsMixOnHome: Bool { didSet { defaults.set(showsMixOnHome, forKey: Keys.homeMix) } }
    /// YouTube Music's charts as a row on Home: the one row there not built from the listener.
    var showsChartsOnHome: Bool { didSet { defaults.set(showsChartsOnHome, forKey: Keys.homeCharts) } }
    /// Recap's card on Home when a recap is due (iPhone).
    var showsRecapOnHome: Bool { didSet { defaults.set(showsRecapOnHome, forKey: Keys.homeRecap) } }
    /// Each card's song under a recap's story; the story's own button turns it off and on.
    var recapSound: Bool { didSet { defaults.set(recapSound, forKey: Keys.recapSound) } }
    /// A notification on the first of the month that the month's Recap is ready. Off until asked for.
    var notifiesRecap: Bool { didSet { defaults.set(notifiesRecap, forKey: Keys.recapNotify) } }
    /// For each profile (UUID string), the year whose "Recap is here" splash was answered (or
    /// skipped, on a new install), so it comes once a season (`RecapSplash`). Per profile, as
    /// each profile's plays make its own year.
    private var recapSplashYears: [String: Int] { didSet { defaults.set(recapSplashYears, forKey: Keys.recapSplash) } }
    func recapSplashYear(for profile: UUID) -> Int? { recapSplashYears[profile.uuidString] }
    func setRecapSplashYear(_ year: Int?, for profile: UUID) { recapSplashYears[profile.uuidString] = year }
    /// Every lyrics service, best first; the order decides which answer wins.
    var lyricsSourceOrder: [LyricsSource] { didSet { defaults.set(lyricsSourceOrder.map(\.rawValue), forKey: Keys.lyricsOrder) } }
    var disabledLyricsSources: Set<LyricsSource> { didSet { defaults.set(disabledLyricsSources.map(\.rawValue), forKey: Keys.lyricsDisabled) } }
    /// Words rise as they start and held notes swell.
    var lyricsMotion: Bool { didSet { defaults.set(lyricsMotion, forKey: Keys.lyricsMotion) } }
    var lyricsSize: LyricsSize { didSet { defaults.set(lyricsSize.rawValue, forKey: Keys.lyricsSize) } }
    var lyricsExtra: LyricsExtra { didSet { defaults.set(lyricsExtra.rawValue, forKey: Keys.lyricsExtra) } }
    var showsBackingVocals: Bool { didSet { defaults.set(showsBackingVocals, forKey: Keys.backingVocals) } }
    /// The second singer of a duet on the right; off, every line sits on the left.
    var duetSides: Bool { didSet { defaults.set(duetSides, forKey: Keys.duetSides) } }
    /// Off, nothing played is added to history, Quick picks or stats.
    var savesListeningHistory: Bool { didSet { defaults.set(savesListeningHistory, forKey: Keys.listeningHistory) } }
    var savesSearchHistory: Bool { didSet { defaults.set(savesSearchHistory, forKey: Keys.searchHistory) } }
    /// Signed in, a video from a channel that isn't subscribed to stays out of the watch history
    /// (and of the account's) unless the listener adds it from the player.
    var recordsOnlySubscribed: Bool { didSet { defaults.set(recordsOnlySubscribed, forKey: Keys.subscribedOnly) } }
    var cacheLimit: CacheLimit { didSet { defaults.set(cacheLimit.rawValue, forKey: Keys.cacheLimit) } }
    /// Buttons beside previous and next that jump back or ahead within the song.
    var showsSkipButtons: Bool { didSet { defaults.set(showsSkipButtons, forKey: Keys.skipButtons) } }
    var skipInterval: SkipInterval { didSet { defaults.set(skipInterval.rawValue, forKey: Keys.skipInterval) } }
    /// The playing song on the listener's Discord profile, through the Discord app on the Mac.
    var sharesOnDiscord: Bool { didSet { defaults.set(sharesOnDiscord, forKey: Keys.discordPresence) } }
    var mode: Mode { didSet { defaults.set(mode.rawValue, forKey: Keys.mode) } }
    /// Video mode (YouTube itself) and the Music/Video switch that leads to it. Off until turned
    /// on in Settings or onboarding; turning it off goes back to music.
    var videoModeEnabled: Bool {
        didSet {
            defaults.set(videoModeEnabled, forKey: Keys.videoModeEnabled)
            if !videoModeEnabled, mode == .video { mode = .music }
        }
    }
    /// The tallest picture a video starts at, in lines (720, 1080…); 0 lets it follow the
    /// connection. 1080p unless chosen otherwise.
    var videoQuality: Int { didSet { defaults.set(videoQuality, forKey: Keys.videoQuality) } }
    /// Every quality Settings offers, tallest first; 0 is Auto. A video offering less plays its best.
    static let videoQualities = [0, 2160, 1440, 1080, 720, 480, 360, 240, 144]
    /// The Mac's watch page in theater mode: the video across the whole page on black, the
    /// details and Up Next under it; off, Up Next sits beside the video. Kept, as YouTube keeps it.
    var videoTheater: Bool { didSet { defaults.set(videoTheater, forKey: Keys.videoTheater) } }
    /// At a video's end, the next in Up Next starts after a short countdown.
    var autoplaysVideos: Bool { didSet { defaults.set(autoplaysVideos, forKey: Keys.videoAutoplay) } }
    /// Touching and holding a video plays it at 2× until the finger lifts.
    var holdsToSpeedUp: Bool { didSet { defaults.set(holdsToSpeedUp, forKey: Keys.videoHoldSpeed) } }
    /// In full screen on the iPhone, sliding up and down the left half sets the brightness.
    var swipesForBrightness: Bool { didSet { defaults.set(swipesForBrightness, forKey: Keys.videoBrightness) } }
    /// The video on the iPhone's watch page with the screen's own rounded corners.
    var playerShadowStrength: Double { didSet { defaults.set(playerShadowStrength, forKey: Keys.videoShadowStrength) } }
    var playerShadowDistance: Double { didSet { defaults.set(playerShadowDistance, forKey: Keys.videoShadowDistance) } }
    /// The watch page takes a faint wash of the video's thumbnail colours.
    var ambientWatchColor: Bool { didSet { defaults.set(ambientWatchColor, forKey: Keys.ambientWatchColor) } }
    /// Videos Koda has read, and moments saved from them, can be found in Spotlight.
    var spotlightVideos: Bool { didSet { defaults.set(spotlightVideos, forKey: Keys.spotlightVideos) } }
    /// Paired Apple TVs get this iPhone's profiles again now and then, while both are on the same Wi-Fi.
    var keepsAppleTVsUpToDate: Bool { didSet { defaults.set(keepsAppleTVsUpToDate, forKey: Keys.keepsAppleTVsUpToDate) } }
    var playerShadow: Bool { didSet { defaults.set(playerShadow, forKey: Keys.videoShadow) } }
    var roundsPlayerCorners: Bool { didSet { defaults.set(roundsPlayerCorners, forKey: Keys.videoRounded) } }
    /// How round the player's bottom corners are, in points; its top stays square.
    var playerCornerRadius: Double { didSet { defaults.set(playerCornerRadius, forKey: Keys.videoCornerRadius) } }
    /// The video on the iPhone's watch page up against the top of the screen, under the status bar.
    var playerAtTop: Bool { didSet { defaults.set(playerAtTop, forKey: Keys.videoAtTop) } }
    /// The welcome and taste setup have been offered on this device, finished or skipped.
    /// Which model reads videos for Ask This Video and Summarize (`AIProvider`), and the model
    /// picked for each cloud provider, by provider id.
    var aiProvider: AIProvider { didSet { defaults.set(aiProvider.rawValue, forKey: Keys.aiProvider) } }
    /// A summary lists the moments to jump to under it; off, it is the overview alone.
    var showsKeyMoments: Bool { didSet { defaults.set(showsKeyMoments, forKey: Keys.keyMoments) } }
    /// How much a video's summary in a list says: a short paragraph, or that and its main points.
    var digestDetail: DigestDetail { didSet { defaults.set(digestDetail.rawValue, forKey: Keys.digestDetail) } }
    private(set) var aiModels: [String: String] { didSet { defaults.set(aiModels, forKey: Keys.aiModels) } }
    var hasSeenOnboarding: Bool { didSet { defaults.set(hasSeenOnboarding, forKey: Keys.onboarding) } }

    func aiModel(for provider: AIProvider) -> String { aiModels[provider.rawValue] ?? "" }

    func setAIModel(_ model: String, for provider: AIProvider) { aiModels[provider.rawValue] = model }

    private enum Keys {
        static let theme = "koda.theme"
        static let accent = "koda.accent"
        static let appIcon = "koda.appIcon"
        static let aiProvider = "koda.ai.provider"
        static let aiModels = "koda.ai.models"
        static let keyMoments = "koda.ai.keyMoments"
        static let digestDetail = "koda.ai.digestDetail"
        static let animatedBackground = "koda.player.animatedBackground"
        static let animatedArt = "koda.player.animatedArt"
        static let festiveSnow = "koda.festive.snow"
        static let festiveLights = "koda.festive.lights"
        static let festiveMusic = "koda.festive.music"
        static let presentOpened = "koda.festive.presentOpened"
        static let festiveIconYear = "koda.festive.iconYear"
        static let festiveIconAuto = "koda.festive.iconAuto"
        static let homeCharts = "koda.home.charts"
        static let homeMix = "koda.home.mix"
        static let homeRecap = "koda.home.recap"
        static let recapSound = "koda.recap.sound"
        static let recapNotify = "koda.recap.notify"
        static let recapSplash = "koda.recap.splashYears"
        static let videoHoverPreview = "koda.video.hoverPreview"
        static let pageWidth = "koda.mac.pageWidth"
        static let sponsorBlock = "koda.video.sponsorBlock"
        static let dislikes = "koda.video.dislikes"
        static let videosToPhotos = "koda.video.saveToPhotos"
        static let lyricsOrder = "koda.lyrics.order"
        static let lyricsDisabled = "koda.lyrics.disabled"
        static let lyricsMotion = "koda.lyrics.motion"
        static let lyricsSize = "koda.lyrics.size"
        static let lyricsExtra = "koda.lyrics.extra"
        static let backingVocals = "koda.lyrics.backingVocals"
        static let duetSides = "koda.lyrics.duetSides"
        static let listeningHistory = "koda.history.listening"
        static let searchHistory = "koda.history.search"
        static let subscribedOnly = "koda.history.subscribedOnly"
        static let cacheLimit = "koda.cache.limit"
        static let skipButtons = "koda.player.skipButtons"
        static let skipInterval = "koda.player.skipInterval"
        static let discordPresence = "koda.discord.presence"
        static let onboarding = "koda.onboarding.seen"
        static let mode = "koda.mode"
        static let videoModeEnabled = "koda.video.enabled"
        static let videoQuality = "koda.video.quality"
        static let videoAutoplay = "koda.video.autoplay"
        static let videoTheater = "koda.video.theater"
        static let videoHoldSpeed = "koda.video.holdSpeed"
        static let videoBrightness = "koda.video.brightnessSwipe"
        static let videoRounded = "koda.video.roundedPlayer"
        static let videoShadow = "koda.video.playerShadow"
        static let ambientWatchColor = "koda.video.ambientColor"
        static let spotlightVideos = "koda.video.spotlight"
        static let keepsAppleTVsUpToDate = "koda.tv.keepUpToDate"
        static let videoShadowStrength = "koda.video.shadowStrength"
        static let videoShadowDistance = "koda.video.shadowDistance"
        static let videoCornerRadius = "koda.video.cornerRadius"
        static let videoAtTop = "koda.video.playerAtTop"
    }

    init() {
        let d = UserDefaults.standard
        theme = d.string(forKey: Keys.theme).flatMap(Theme.init(rawValue:)) ?? .system
        accent = d.string(forKey: Keys.accent).flatMap(Accent.init(rawValue:)) ?? .standard
        animatesPlayerBackground = d.object(forKey: Keys.animatedBackground) as? Bool ?? true
        // Wi-Fi only to begin with: a new album's loop is a few megabytes, about a song's worth.
        animatedArt = d.string(forKey: Keys.animatedArt).flatMap(AnimatedArt.init(rawValue:)) ?? .wifiOnly
        appIcon = d.string(forKey: Keys.appIcon).flatMap(AppIcon.init(rawValue:)) ?? .standard
        aiProvider = d.string(forKey: Keys.aiProvider).flatMap(AIProvider.init(rawValue:)) ?? .apple
        showsKeyMoments = d.object(forKey: Keys.keyMoments) as? Bool ?? false
        digestDetail = d.string(forKey: Keys.digestDetail).flatMap(DigestDetail.init(rawValue:)) ?? .standard
        aiModels = d.dictionary(forKey: Keys.aiModels) as? [String: String] ?? [:]
        festiveSnow = d.object(forKey: Keys.festiveSnow) as? Bool ?? true
        festiveLights = d.object(forKey: Keys.festiveLights) as? Bool ?? true
        festiveMusic = d.object(forKey: Keys.festiveMusic) as? Bool ?? true
        presentOpenedYear = d.integer(forKey: Keys.presentOpened)
        festiveIconYear = d.integer(forKey: Keys.festiveIconYear)
        festiveIconAuto = d.bool(forKey: Keys.festiveIconAuto)
        showsChartsOnHome = d.object(forKey: Keys.homeCharts) as? Bool ?? true
        showsMixOnHome = d.object(forKey: Keys.homeMix) as? Bool ?? true
        showsRecapOnHome = d.object(forKey: Keys.homeRecap) as? Bool ?? true
        recapSound = d.object(forKey: Keys.recapSound) as? Bool ?? true
        notifiesRecap = d.bool(forKey: Keys.recapNotify)
        recapSplashYears = d.dictionary(forKey: Keys.recapSplash) as? [String: Int] ?? [:]
        previewsVideosOnHover = d.object(forKey: Keys.videoHoverPreview) as? Bool ?? true
        pageWidth = d.string(forKey: Keys.pageWidth).flatMap(PageWidth.init(rawValue:)) ?? .standard
        skipsSponsors = d.bool(forKey: Keys.sponsorBlock)
        showsDislikes = d.bool(forKey: Keys.dislikes)
        savesVideosToPhotos = d.bool(forKey: Keys.videosToPhotos)
        // Services added in a later version join at the end of a saved order.
        let saved = (d.stringArray(forKey: Keys.lyricsOrder) ?? []).compactMap(LyricsSource.init(rawValue:))
        lyricsSourceOrder = saved + LyricsSource.allCases.filter { !saved.contains($0) }
        disabledLyricsSources = Set((d.stringArray(forKey: Keys.lyricsDisabled) ?? []).compactMap(LyricsSource.init(rawValue:)))
        lyricsMotion = d.object(forKey: Keys.lyricsMotion) as? Bool ?? true
        lyricsSize = d.string(forKey: Keys.lyricsSize).flatMap(LyricsSize.init(rawValue:)) ?? .standard
        lyricsExtra = d.string(forKey: Keys.lyricsExtra).flatMap(LyricsExtra.init(rawValue:)) ?? .off
        showsBackingVocals = d.object(forKey: Keys.backingVocals) as? Bool ?? true
        duetSides = d.object(forKey: Keys.duetSides) as? Bool ?? true
        savesListeningHistory = d.object(forKey: Keys.listeningHistory) as? Bool ?? true
        savesSearchHistory = d.object(forKey: Keys.searchHistory) as? Bool ?? true
        recordsOnlySubscribed = d.object(forKey: Keys.subscribedOnly) as? Bool ?? true
        cacheLimit = (d.object(forKey: Keys.cacheLimit) as? Int64).flatMap(CacheLimit.init(rawValue:)) ?? .standard
        showsSkipButtons = d.object(forKey: Keys.skipButtons) as? Bool ?? true
        skipInterval = (d.object(forKey: Keys.skipInterval) as? Int).flatMap(SkipInterval.init(rawValue:)) ?? .ten
        sharesOnDiscord = d.object(forKey: Keys.discordPresence) as? Bool ?? false
        hasSeenOnboarding = d.bool(forKey: Keys.onboarding)
        let savedMode = d.string(forKey: Keys.mode).flatMap(Mode.init(rawValue:)) ?? .music
        mode = savedMode
        // Someone already in video mode keeps it.
        videoModeEnabled = d.object(forKey: Keys.videoModeEnabled) as? Bool ?? (savedMode == .video)
        videoQuality = d.object(forKey: Keys.videoQuality) as? Int ?? 1080
        autoplaysVideos = d.object(forKey: Keys.videoAutoplay) as? Bool ?? true
        videoTheater = d.bool(forKey: Keys.videoTheater)
        holdsToSpeedUp = d.object(forKey: Keys.videoHoldSpeed) as? Bool ?? true
        swipesForBrightness = d.object(forKey: Keys.videoBrightness) as? Bool ?? true
        roundsPlayerCorners = d.bool(forKey: Keys.videoRounded)
        playerShadow = d.bool(forKey: Keys.videoShadow)
        ambientWatchColor = d.object(forKey: Keys.ambientWatchColor) as? Bool ?? true
        spotlightVideos = d.object(forKey: Keys.spotlightVideos) as? Bool ?? true
        keepsAppleTVsUpToDate = d.object(forKey: Keys.keepsAppleTVsUpToDate) as? Bool ?? true
        playerShadowStrength = d.object(forKey: Keys.videoShadowStrength) as? Double ?? 0.85
        playerShadowDistance = d.object(forKey: Keys.videoShadowDistance) as? Double ?? 24
        playerCornerRadius = d.object(forKey: Keys.videoCornerRadius) as? Double ?? 32
        playerAtTop = d.bool(forKey: Keys.videoAtTop)
    }

    /// The services to ask, best first.
    var lyricsSources: [LyricsSource] { lyricsSourceOrder.filter { !disabledLyricsSources.contains($0) } }

    func isEnabled(_ source: LyricsSource) -> Bool { !disabledLyricsSources.contains(source) }

    /// The last enabled service cannot be turned off; lyrics need somewhere to come from.
    func setEnabled(_ source: LyricsSource, _ on: Bool) {
        if on {
            disabledLyricsSources.remove(source)
        } else if lyricsSources.count > 1 {
            disabledLyricsSources.insert(source)
        }
    }
}

extension AppSettings {
    /// Where a Mac page stops widening in a wide window: at a comfortable reading width and
    /// centred (Default), wider, or the whole window.
    enum PageWidth: String, CaseIterable, Identifiable {
        case standard, wide, full

        var id: Self { self }

        var title: String {
            switch self {
            case .standard: "Default"
            case .wide: "Wide"
            case .full: "Full Width"
            }
        }

        var maxWidth: CGFloat {
            switch self {
            case .standard: 1500
            case .wide: 2000
            case .full: .infinity
            }
        }
    }
}

private extension Color {
    /// One colour for light appearance and another for dark, from six-digit hex. Nonisolated: the
    /// system resolves it off the main thread while rendering.
    nonisolated static func adaptive(light: String, dark: String) -> Color {
        let light = Color(hex: light) ?? .gray, dark = Color(hex: dark) ?? .gray
        #if os(iOS)
        let lightColor = UIColor(light), darkColor = UIColor(dark)
        return Color(UIColor { @Sendable traits in traits.userInterfaceStyle == .dark ? darkColor : lightColor })
        #else
        let lightColor = NSColor(light), darkColor = NSColor(dark)
        return Color(NSColor(name: nil) { @Sendable appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? darkColor : lightColor
        })
        #endif
    }
}

// MARK: iCloud sync of settings

extension AppSettings {
    /// The settings kept the same on every device. A choice that suits one device and not another (how the
    /// player sits on a phone, a Mac's page width, the cache, the app icon) is left out and stays on it.
    private static let syncedKeys = [
        Keys.theme, Keys.accent, Keys.animatedBackground, Keys.animatedArt, Keys.homeCharts, Keys.homeMix,
        Keys.sponsorBlock, Keys.dislikes, Keys.lyricsOrder, Keys.lyricsDisabled, Keys.lyricsMotion, Keys.lyricsSize,
        Keys.lyricsExtra, Keys.backingVocals, Keys.duetSides, Keys.listeningHistory, Keys.searchHistory, Keys.subscribedOnly,
        Keys.skipButtons, Keys.skipInterval, Keys.videoAutoplay, Keys.ambientWatchColor, Keys.spotlightVideos,
        Keys.aiProvider, Keys.aiModels, Keys.keyMoments, Keys.digestDetail,
    ]

    /// What of them has been chosen on this device: a setting never touched isn't in the defaults, and isn't here.
    func syncValues() -> [String: SettingValue] {
        let defaults = UserDefaults.standard
        return Dictionary(uniqueKeysWithValues: Self.syncedKeys.compactMap { key in
            SettingValue(defaults.object(forKey: key)).map { (key, $0) }
        })
    }

    /// Take what other devices chose: written to the defaults, then read back the way it is at launch,
    /// so each setting is parsed in the one place that knows its kind.
    func applySynced(_ values: [String: SettingValue]) {
        let defaults = UserDefaults.standard
        var any = false
        for (key, value) in values where Self.syncedKeys.contains(key) {
            defaults.set(value.object, forKey: key)
            any = true
        }
        guard any else { return }
        let fresh = AppSettings()
        func take<Value: Equatable>(_ path: ReferenceWritableKeyPath<AppSettings, Value>) {
            if self[keyPath: path] != fresh[keyPath: path] { self[keyPath: path] = fresh[keyPath: path] }
        }
        take(\.theme)
        take(\.accent)
        take(\.animatesPlayerBackground)
        take(\.animatedArt)
        take(\.showsChartsOnHome)
        take(\.showsMixOnHome)
        take(\.skipsSponsors)
        take(\.showsDislikes)
        take(\.lyricsSourceOrder)
        take(\.disabledLyricsSources)
        take(\.lyricsMotion)
        take(\.lyricsSize)
        take(\.lyricsExtra)
        take(\.showsBackingVocals)
        take(\.duetSides)
        take(\.savesListeningHistory)
        take(\.savesSearchHistory)
        take(\.recordsOnlySubscribed)
        take(\.showsSkipButtons)
        take(\.skipInterval)
        take(\.autoplaysVideos)
        take(\.ambientWatchColor)
        take(\.spotlightVideos)
        take(\.aiProvider)
        take(\.aiModels)
        take(\.showsKeyMoments)
        take(\.digestDetail)
    }
}

import KodaCore
import SwiftUI

/// The topics YouTube keeps a page of shelves for, offered to everyone, signed in or not:
/// Explore in the Mac's sidebar, and in the iPhone's video Search before a search.
enum ExploreTopic: String, CaseIterable, Identifiable, Hashable {
    case music, live, news, sports, learning

    var id: Self { self }

    var title: String {
        switch self {
        case .music: "Music"
        case .live: "Live"
        case .news: "News"
        case .sports: "Sports"
        case .learning: "Learning"
        }
    }

    var systemImage: String {
        switch self {
        case .music: "music.note"
        case .live: "dot.radiowaves.left.and.right"
        case .news: "newspaper"
        case .sports: "sportscourt"
        case .learning: "lightbulb"
        }
    }

    /// The topic's channel [verified October 2026]. Gaming's page has a single short shelf, so
    /// it isn't offered.
    var browseId: String {
        switch self {
        case .music: "UC-9-kyTW8ZkZNDHQJ6FgpwQ"
        case .live: "UC4R8DWoMoI7CAwX8_LjQHig"
        case .news: "UCYfdidRxbB8Qhf0Nx7ioOYw"
        case .sports: "UCEgdi0XIXXZ-qJOFPf4JSKw"
        case .learning: "UCtFRv9O2AHqOZjjynzrv-xg"
        }
    }
}

/// A topic's shelves of videos, each a row that scrolls sideways.
struct ExploreView: View {
    let topic: ExploreTopic
    @Environment(AppModel.self) private var app
    @State private var state: LoadState<[VideoShelf]> = .loading

    private static let placeholder = (0..<3).map { _ in VideoShelf(title: "A shelf of videos", videos: Array(Video.placeholders.prefix(4))) }

    var body: some View {
        Group {
            if Platform.isMac {
                MacPage {
                    MacPageTitle(title: topic.title, subtitle: "Explore")
                    content
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 28) { content }
                        .padding(.vertical, 8)
                }
                .pullToRefresh {
                    await app.music.clearPageCache()
                    await load()
                }
            }
        }
        .navigationTitle(topic.title)
        .task { if state.value == nil { await load() } }
    }

    @ViewBuilder
    private var content: some View {
        switch state {
        case .loading:
            shelves(Self.placeholder).loadingPlaceholder()
        case .failed(let message):
            ContentUnavailableView {
                Label("Couldn't Load \(topic.title)", systemImage: "wifi.exclamationmark")
            } description: {
                Text(message)
            } actions: {
                Button("Try Again") { Task { await load() } }.buttonStyle(.glass)
            }
            .frame(maxWidth: .infinity, minHeight: 320)
        case .loaded(let loaded):
            shelves(loaded)
        }
    }

    @ViewBuilder
    private func shelves(_ shelves: [VideoShelf]) -> some View {
        ForEach(shelves) { shelf in
            if Platform.isMac {
                MacShelf(title: shelf.title) { cards(shelf.videos, width: 280) }
            } else {
                ShelfView(title: shelf.title) { cards(shelf.videos, width: 260) }
            }
        }
    }

    private func cards(_ videos: [Video], width: CGFloat) -> some View {
        ForEach(videos) { video in
            NavigationLink(value: Route.video(video)) {
                VideoCard(video: video, width: width).frame(width: width)
            }
            .buttonStyle(.plain)
            .videoMenu(video)
        }
    }

    private func load() async {
        do {
            state = .loaded(try await app.music.explore(topic.browseId))
        } catch {
            if state.value == nil { state = .failed(error.friendlyMessage) }
        }
    }
}

/// A playlist of videos: Watch Later and Liked Videos, the account's own.
struct VideoPlaylistView: View {
    let playlistId: String
    let title: String
    @Environment(AppModel.self) private var app
    @Environment(Library.self) private var library
    @State private var state: LoadState<VideoPage> = .loading
    @State private var isLoadingMore = false
    @State private var options = DigestListOptions()
    /// The videos to summarize once the listener has confirmed who reads them.
    @State private var confirming: [Video]?
    /// Videos taken out of this playlist here, hidden at once and not asked for again.
    @State private var removed: Set<String> = []
    @State private var removalFailed = false

    private var systemImage: String { playlistId == "WL" ? "clock" : playlistId == "LL" ? "hand.thumbsup" : "list.bullet.rectangle" }

    /// Any playlist but Watch Later and Liked videos (which have their own ways) can have
    /// videos taken out of it, signed in; YouTube refuses for one the account only saved.
    private var canRemove: Bool {
        app.roster.active.isSignedIn && !app.roster.active.isExpired && !["WL", "LL"].contains(playlistId)
    }

    var body: some View {
        Group {
            if Platform.isMac {
                MacPage {
                    MacPageTitle(title: title) {
                        Button("Refresh", systemImage: "arrow.clockwise") { Task { await load() } }
                            .labelStyle(.iconOnly)
                            .keyboardShortcut("r", modifiers: .command)
                        if playlistId == "WL", !library.setAside.isEmpty {
                            NavigationLink(value: Route.setAside) { Label("Set Aside (\(library.setAside.count))", systemImage: "archivebox") }
                        }
                        if let page = state.value, !page.videos.isEmpty { digestMenu(page).labelStyle(.iconOnly) }
                    }
                    content
                }
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) { content }
                        .padding(.vertical, 8)
                }
                .pullToRefresh {
                    await app.music.clearPageCache()
                    await load()
                }
                .toolbar {
                    if playlistId == "WL", !library.setAside.isEmpty {
                        ToolbarItem { NavigationLink(value: Route.setAside) { Label("Set Aside", systemImage: "archivebox") } }
                    }
                    if let page = state.value, !page.videos.isEmpty { ToolbarItem { digestMenu(page) } }
                }
            }
        }
        .safeAreaInset(edge: .bottom) { DigestProgressBar() }
        .animation(.smooth, value: app.digests.isRunning)
        .summarizeConfirmation($confirming)
        .alert("Couldn't Remove Video", isPresented: $removalFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("YouTube only lets you take videos out of playlists you made.")
        }
        .navigationTitle(title)
        .task { await load() }
        .digestsLoaded()
    }

    private func digestMenu(_ page: VideoPage) -> some View {
        DigestMenu(options: $options, originalTitle: "Date Saved", scope: title, videos: shown(page.videos), confirming: $confirming)
    }

    @ViewBuilder
    private var content: some View {
        switch state {
        case .loading:
            rows([DigestSection(title: "", videos: Video.placeholders)], digests: false).loadingPlaceholder()
        case .failed(let message):
            ContentUnavailableView {
                Label("Couldn't Load \(title)", systemImage: "wifi.exclamationmark")
            } description: {
                Text(message)
            } actions: {
                Button("Try Again") { Task { await load() } }.buttonStyle(.glass)
            }
            .frame(maxWidth: .infinity, minHeight: 320)
        case .loaded(let page) where page.videos.isEmpty:
            ContentUnavailableView(playlistId == "WL" ? "Nothing Saved for Later" : playlistId == "LL" ? "No Liked Videos" : "No Videos",
                                   systemImage: systemImage,
                                   description: Text(playlistId == "WL" ? "Videos you save to Watch Later on YouTube appear here."
                                                     : playlistId == "LL" ? "Videos you like appear here." : "This playlist has no videos."))
                .frame(maxWidth: .infinity, minHeight: 320)
        case .loaded(let page):
            let videos = shown(page.videos)
            DigestFilterBar(options: $options, videos: videos)
            let sections = options.sections(videos, digests: app.digests.digests)
            if sections.allSatisfy({ $0.videos.isEmpty }) {
                DigestNoMatches(options: $options)
            } else {
                rows(sections, digests: true)
            }
            if page.continuation != nil {
                LoadMoreTrigger { await loadMore() }
            }
        }
    }

    @ViewBuilder
    private func rows(_ sections: [DigestSection], digests: Bool) -> some View {
        ForEach(sections) { section in
            if section.title.isEmpty == false {
                Text(section.title)
                    .font(.scaled(.subheadline).weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, VideoMetrics.side)
                    .padding(.top, 6)
            }
            if Platform.isMac {
                VideoCardGrid(videos: section.videos, remove: canRemove ? { take($0) } : nil, removeTitle: "Remove from Playlist",
                              summarize: digests ? { confirming = [$0] } : nil, showsMarks: true)
            } else {
                ForEach(section.videos) { video in
                    VStack(alignment: .leading, spacing: 8) {
                        NavigationLink(value: Route.video(video)) { VideoRow(video: video, showsMark: true) }
                            .buttonStyle(.plain)
                            .videoMenu(video) {
                                if digests, case .available = app.digests.status(video) {
                                    Button("Summarize", systemImage: "sparkles") { confirming = [video] }
                                }
                                if digests, !app.digests.rewritable(in: [video]).isEmpty {
                                    Button("Rewrite Summary", systemImage: "arrow.triangle.2.circlepath") { confirming = [video] }
                                }
                                if canRemove {
                                    Button("Remove from Playlist", systemImage: "minus.circle", role: .destructive) { take(video) }
                                }
                            }
                        if digests { DigestLine(video: video) { confirming = [video] } }
                    }
                    .padding(.horizontal, VideoMetrics.side)
                }
            }
        }
    }

    /// Watch Later without what was taken out of it here, so a removal shows at once.
    private func shown(_ videos: [Video]) -> [Video] {
        playlistId == "WL" ? videos.filter { app.watchLater[$0.id] != false && !library.isSetAside($0.id) }
                           : videos.filter { !removed.contains($0.id) }
    }

    /// Out of the list at once; back, with a message, if YouTube won't.
    private func take(_ video: Video) {
        removed.insert(video.id)
        Task {
            if await app.removeFromVideoPlaylist(video.id, playlistId: playlistId) {
                // The next load must not bring it back from a kept page.
                await app.music.clearPageCache()
            } else {
                removed.remove(video.id)
                removalFailed = true
            }
        }
    }

    /// Everything on Watch Later is in it: its menus offer Remove.
    private func noteSaved(_ videos: [Video]) {
        guard playlistId == "WL" else { return }
        for video in videos where app.watchLater[video.id] == nil { app.watchLater[video.id] = true }
    }

    private func load() async {
        do {
            let page = try await app.music.videoPlaylist(playlistId).videos
            noteSaved(page.videos)
            state = .loaded(page)
        } catch {
            if state.value == nil { state = .failed(error.friendlyMessage) }
        }
    }

    private func loadMore() async {
        guard !isLoadingMore, var page = state.value, let token = page.continuation else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        guard let more = try? await app.music.moreVideos(token, from: .browse) else { return }
        let known = Set(page.videos.map(\.id))
        page.videos += more.videos.filter { !known.contains($0.id) }
        noteSaved(more.videos)
        page.continuation = more.continuation
        state = .loaded(page)
    }
}

/// Every channel the account subscribes to, as YouTube's sidebar lists them.
/// The playlists the account made or saved on YouTube, each opening like Watch Later does.
struct SavedVideoPlaylistsView: View {
    @Environment(AppModel.self) private var app
    @Environment(Library.self) private var library
    @State private var failed = false
    @State private var deleting: VideoPlaylist?

    private var signedIn: Bool { app.roster.active.isSignedIn && !app.roster.active.isExpired }

    var body: some View {
        Group {
            if Platform.isMac {
                MacPage {
                    MacPageTitle(title: "Playlists", subtitle: subtitle) { newButton }
                    sections(minimum: 200)
                }
            } else {
                ScrollView {
                    sections(minimum: 160).padding(.vertical, 12)
                }
                .pullToRefresh {
                    guard signedIn else { return }
                    await app.music.clearPageCache()
                    await app.loadSavedVideoPlaylists()
                }
                .toolbar { ToolbarItem { newButton } }
            }
        }
        .navigationTitle("Playlists")
        .task {
            guard signedIn else { return }
            await app.loadSavedVideoPlaylists()
            failed = app.savedVideoPlaylists == nil
        }
        .confirmationDialog("Delete this playlist?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { playlist in
            Button("Delete “\(playlist.name)”", role: .destructive) { library.deleteVideoPlaylist(playlist.id) }
        } message: { _ in
            Text("The videos stay wherever else you saved them.")
        }
    }

    private var subtitle: String {
        let made = library.videoPlaylists.count
        guard signedIn, let saved = app.savedVideoPlaylists else { return "\(made) in Koda" }
        return "\(made) in Koda · \(saved.count) on YouTube"
    }

    private var newButton: some View {
        Button("New Playlist", systemImage: "plus") { app.playlistDraft = PlaylistDraft(video: nil) }
    }

    private func header(_ title: String) -> some View {
        Text(title)
            .font(.scaled(.subheadline).weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, VideoMetrics.side)
    }

    @ViewBuilder
    private func sections(minimum: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            header("Made in Koda")
            if library.videoPlaylists.isEmpty {
                ContentUnavailableView {
                    Label("No Playlists Yet", systemImage: "text.badge.plus")
                } description: {
                    Text("Collect videos from any channel. Open a video's menu and choose Add to Playlist.")
                } actions: {
                    Button("New Playlist") { app.playlistDraft = PlaylistDraft(video: nil) }.buttonStyle(.glass)
                }
                .frame(maxWidth: .infinity, minHeight: 220)
            } else {
                grid(minimum: minimum) {
                    ForEach(library.videoPlaylists) { playlist in
                        NavigationLink(value: Route.kodaVideoPlaylist(playlist.id)) {
                            SavedPlaylistCard(title: playlist.name,
                                              count: playlist.videos.count == 1 ? "1 video" : "\(playlist.videos.count) videos",
                                              thumbnail: playlist.videos.first?.thumbnailURL)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("Delete Playlist…", systemImage: "trash", role: .destructive) { deleting = playlist }
                        }
                    }
                }
            }
            if signedIn { youTube(minimum: minimum) }
        }
    }

    @ViewBuilder
    private func youTube(minimum: CGFloat) -> some View {
        header("On YouTube").padding(.top, 8)
        if let playlists = app.savedVideoPlaylists, !playlists.isEmpty {
            grid(minimum: minimum) {
                ForEach(playlists) { playlist in
                    NavigationLink(value: Route.videoPlaylist(id: playlist.id, title: playlist.title)) {
                        SavedPlaylistCard(title: playlist.title, count: playlist.count, thumbnail: playlist.thumbnail?.url)
                    }
                    .buttonStyle(.plain)
                }
            }
        } else if app.savedVideoPlaylists == nil, !failed {
            ProgressView().frame(maxWidth: .infinity, minHeight: 120)
        } else if failed {
            ContentUnavailableView("Couldn't Load Playlists", systemImage: "wifi.exclamationmark",
                                   description: Text("Check your connection and try again."))
                .frame(maxWidth: .infinity, minHeight: 200)
        } else {
            ContentUnavailableView("No Playlists on YouTube", systemImage: "list.bullet.rectangle",
                                   description: Text("Playlists you make or save on YouTube appear here."))
                .frame(maxWidth: .infinity, minHeight: 200)
        }
    }

    private func grid<Cards: View>(minimum: CGFloat, @ViewBuilder _ cards: () -> Cards) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: minimum), spacing: 16, alignment: .top)], spacing: 22) { cards() }
            .padding(.horizontal, VideoMetrics.side)
    }
}

/// A playlist as a card: its first video's frame stacked over two cards behind it, the way a
/// playlist is drawn on YouTube, with how many videos it holds.
struct SavedPlaylistCard: View {
    let title: String
    let count: String?
    let thumbnail: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .bottomTrailing) {
                stack
                if let count {
                    Label(count, systemImage: "play.square.stack")
                        .font(.scaled(.caption).weight(.semibold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(.ultraThinMaterial, in: .capsule)
                        .padding(8)
                }
            }
            Text(title)
                .font(.scaled(.subheadline).weight(.semibold))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
        }
        .accessibilityElement(children: .combine)
    }

    private var stack: some View {
        AsyncImage(url: thumbnail) { image in
            image.resizable().aspectRatio(16 / 9, contentMode: .fill)
        } placeholder: {
            Rectangle().fill(.quaternary)
                .overlay { Image(systemName: "list.bullet.rectangle").font(.title2).foregroundStyle(.tertiary) }
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .clipShape(.rect(cornerRadius: 12, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.08)) }
        // Two cards behind, as tall as the frame and narrower, lifted so their tops show.
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(0.07))
                    .padding(.horizontal, 24).offset(y: -12)
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(0.14))
                    .padding(.horizontal, 12).offset(y: -6)
            }
        }
        .padding(.top, 12)
    }
}

/// The subscribed channels A to Z under pinned letters, with an index down the edge: drag along it
/// to jump, a tick for each letter and the letter large in the middle while the finger is down.
/// iPad: channels in horizontal rows under their letter, the way Home lays out its shelves.
private struct ChannelRows<Cell: View>: View {
    let channels: [ChannelRef]
    let favorites: [String]
    @ViewBuilder let cell: (ChannelRef) -> Cell

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 28) {
                ForEach(ChannelRef.directory(channels, favorites: favorites)) { group in
                    VStack(alignment: .leading, spacing: 14) {
                        SectionHeader(title: group.letter == ChannelRef.favoritesLetter ? "Favorites" : group.letter)
                            .padding(.horizontal, VideoMetrics.side)
                        ScrollView(.horizontal) {
                            LazyHStack(alignment: .top, spacing: 28) {
                                ForEach(group.channels, id: \.self) { cell($0).frame(width: 110) }
                            }
                            .padding(.horizontal, VideoMetrics.side)
                        }
                        .scrollIndicators(.hidden)
                    }
                }
            }
            .padding(.vertical, 12)
        }
    }
}

private struct ChannelDirectory<Cell: View>: View {
    let channels: [ChannelRef]
    let favorites: [String]
    @ViewBuilder let cell: (ChannelRef) -> Cell
    @State private var active: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let groups = ChannelRef.directory(channels, favorites: favorites)
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 12, alignment: .top)], spacing: 20, pinnedViews: [.sectionHeaders]) {
                    ForEach(groups) { group in
                        Section {
                            ForEach(group.channels, id: \.self) { cell($0) }
                        } header: {
                            LetterPill(letter: group.letter)
                        }
                    }
                }
                .padding(.leading, VideoMetrics.side)
                .padding(.trailing, VideoMetrics.side + 14)
                .padding(.bottom, 12)
            }
            .overlay(alignment: .trailing) {
                if groups.count > 1 {
                    LetterIndex(letters: groups.map(\.letter), active: $active) { letter in
                        proxy.scrollTo(letter, anchor: .top)
                    }
                    .padding(.trailing, 2)
                }
            }
        }
        .overlay {
            if let active {
                Group {
                    if active == ChannelRef.favoritesLetter {
                        Image(systemName: "star.fill").font(.system(size: 44))
                    } else {
                        Text(active).font(.system(size: 56, weight: .bold, design: .rounded))
                    }
                }
                    .frame(width: 104, height: 104)
                    .background(.regularMaterial, in: .rect(cornerRadius: 24, style: .continuous))
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.9)))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .animation(.snappy(duration: 0.15), value: active)
        .sensoryFeedback(.selection, trigger: active)
    }
}

/// A small glass pill that floats over the avatars while its group scrolls.
private struct LetterPill: View {
    let letter: String

    var body: some View {
        Group {
            if letter == ChannelRef.favoritesLetter {
                Label("Favorites", systemImage: "star.fill").labelStyle(.titleAndIcon)
            } else {
                Text(letter)
            }
        }
            .font(.scaled(.subheadline).weight(.bold))
            .frame(minWidth: 18)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .glassEffect(.regular, in: .capsule)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
            .id(letter)
            .accessibilityAddTraits(.isHeader)
    }
}

/// The letters down the edge. A drag picks the letter under the finger; it is a shortcut, so
/// VoiceOver skips it and uses the headers.
private struct LetterIndex: View {
    let letters: [String]
    @Binding var active: String?
    let jump: (String) -> Void
    private let row: CGFloat = 16

    var body: some View {
        VStack(spacing: 0) {
            ForEach(letters, id: \.self) { letter in
                Group {
                    if letter == ChannelRef.favoritesLetter {
                        Image(systemName: "star.fill").font(.system(size: 9))
                    } else {
                        Text(letter).minimumScaleFactor(0.6)
                    }
                }
                .font(.caption2.weight(.semibold))
                .frame(width: 20, height: row)
            }
        }
        .foregroundStyle(.tint)
        .contentShape(.rect)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    let index = min(max(Int(drag.location.y / row), 0), letters.count - 1)
                    guard active != letters[index] else { return }
                    active = letters[index]
                    jump(letters[index])
                }
                .onEnded { _ in active = nil }
        )
        .accessibilityHidden(true)
    }
}

/// A channel's picture, with a faint ring so dark ones keep their edge, that gives under the finger.
private struct ChannelPress: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.93 : 1)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .animation(.snappy(duration: 0.2), value: configuration.isPressed)
    }
}

struct SubscribedChannelsView: View {
    @Environment(AppModel.self) private var app
    @Environment(Library.self) private var library

    var body: some View {
        Group {
            if let channels = app.subscribedChannels, !channels.isEmpty {
                if Platform.isMac {
                    MacPage {
                        MacPageTitle(title: "Channels")
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 130, maximum: 160), spacing: 20, alignment: .top)], spacing: 24,
                                  pinnedViews: [.sectionHeaders]) {
                            ForEach(ChannelRef.directory(channels, favorites: library.favoriteChannels)) { group in
                                Section {
                                    ForEach(group.channels, id: \.self) { cell($0) }
                                } header: {
                                    LetterPill(letter: group.letter)
                                }
                            }
                        }
                        .padding(.horizontal, VideoMetrics.side)
                    }
                } else if Platform.isPad {
                    ChannelRows(channels: channels, favorites: library.favoriteChannels) { cell($0, avatar: 76) }
                        .pullToRefresh {
                            await app.music.clearPageCache()
                            await app.loadSubscribedChannels()
                        }
                } else {
                    ChannelDirectory(channels: channels, favorites: library.favoriteChannels) { cell($0, avatar: 76) }
                        .pullToRefresh {
                            await app.music.clearPageCache()
                            await app.loadSubscribedChannels()
                        }
                }
            } else if app.subscribedChannels == nil {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView("No Subscriptions", systemImage: "person.2",
                                       description: Text("Channels you subscribe to appear here."))
            }
        }
        .navigationTitle("Channels")
        .sensoryFeedback(.success, trigger: library.favoriteChannels)
        .task { if app.subscribedChannels == nil { await app.loadSubscribedChannels() } }
    }

    @ViewBuilder
    private func cell(_ channel: ChannelRef, avatar size: CGFloat = 96) -> some View {
        if let id = channel.id {
            NavigationLink(value: Route.channel(id: id, name: channel.name)) {
                VStack(spacing: 8) {
                    ChannelAvatar(avatar: channel.avatar, size: size)
                        .overlay { Circle().strokeBorder(.white.opacity(0.1)) }
                    Text(channel.name)
                        .font(.scaled(Platform.isMac ? .subheadline : .footnote).weight(.medium))
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .contentShape(.rect)
            }
            .buttonStyle(ChannelPress())
            .contextMenu { FavoriteChannelButton(id: id) }
            .accessibilityValue(library.isFavoriteChannel(id) ? "Favorite" : "")
        }
    }
}

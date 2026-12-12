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
                .refreshable { await load() }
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
            .contextMenu { VideoMenuItems(video: video) }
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
    @State private var state: LoadState<VideoPage> = .loading
    @State private var isLoadingMore = false
    @State private var options = DigestListOptions()
    /// The videos to summarize once the listener has confirmed who reads them.
    @State private var confirming: [Video]?

    private var systemImage: String { playlistId == "WL" ? "clock" : "hand.thumbsup" }

    var body: some View {
        Group {
            if Platform.isMac {
                MacPage {
                    MacPageTitle(title: title) {
                        Button("Refresh", systemImage: "arrow.clockwise") { Task { await load() } }
                            .labelStyle(.iconOnly)
                            .keyboardShortcut("r", modifiers: .command)
                        if let page = state.value, !page.videos.isEmpty { digestMenu(page).labelStyle(.iconOnly) }
                    }
                    content
                }
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) { content }
                        .padding(.vertical, 8)
                }
                .refreshable { await load() }
                .toolbar {
                    if let page = state.value, !page.videos.isEmpty { ToolbarItem { digestMenu(page) } }
                }
            }
        }
        .safeAreaInset(edge: .bottom) { DigestProgressBar() }
        .animation(.smooth, value: app.digests.isRunning)
        .summarizeConfirmation($confirming)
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
            ContentUnavailableView(playlistId == "WL" ? "Nothing Saved for Later" : "No Liked Videos", systemImage: systemImage,
                                   description: Text(playlistId == "WL" ? "Videos you save to Watch Later on YouTube appear here."
                                                     : "Videos you like appear here."))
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
                VideoCardGrid(videos: section.videos, summarize: digests ? { confirming = [$0] } : nil)
            } else {
                ForEach(section.videos) { video in
                    VStack(alignment: .leading, spacing: 8) {
                        NavigationLink(value: Route.video(video)) { VideoRow(video: video) }
                            .buttonStyle(.plain)
                            .contextMenu {
                                VideoMenuItems(video: video)
                                if digests, case .available = app.digests.status(video) {
                                    Button("Summarize", systemImage: "sparkles") { confirming = [video] }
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
        playlistId == "WL" ? videos.filter { app.watchLater[$0.id] != false } : videos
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
    @State private var failed = false

    var body: some View {
        Group {
            if let playlists = app.savedVideoPlaylists, !playlists.isEmpty {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 16, alignment: .top)], spacing: 22) {
                        ForEach(playlists) { playlist in
                            NavigationLink(value: Route.videoPlaylist(id: playlist.id, title: playlist.title)) {
                                SavedPlaylistCard(playlist: playlist)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, VideoMetrics.side)
                    .padding(.vertical, 12)
                }
                .refreshable { await app.loadSavedVideoPlaylists() }
            } else if app.savedVideoPlaylists == nil, !failed {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if failed {
                ContentUnavailableView("Couldn't Load Playlists", systemImage: "wifi.exclamationmark",
                                       description: Text("Check your connection and try again."))
            } else {
                ContentUnavailableView("No Playlists", systemImage: "list.bullet.rectangle",
                                       description: Text("Playlists you make or save on YouTube appear here."))
            }
        }
        .navigationTitle("Playlists")
        .task {
            await app.loadSavedVideoPlaylists()
            failed = app.savedVideoPlaylists == nil
        }
    }
}

/// A playlist as a card: its first video's frame stacked over two cards behind it, the way a
/// playlist is drawn on YouTube, with how many videos it holds.
private struct SavedPlaylistCard: View {
    let playlist: VideoPlaylistSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .bottomTrailing) {
                stack
                if let count = playlist.count {
                    Label(count, systemImage: "play.square.stack")
                        .font(.scaled(.caption).weight(.semibold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(.ultraThinMaterial, in: .capsule)
                        .padding(8)
                }
            }
            Text(playlist.title)
                .font(.scaled(.subheadline).weight(.semibold))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
        }
        .accessibilityElement(children: .combine)
    }

    private var stack: some View {
        AsyncImage(url: playlist.thumbnail?.url) { image in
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

struct SubscribedChannelsView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Group {
            if let channels = app.subscribedChannels, !channels.isEmpty {
                if Platform.isMac {
                    MacPage {
                        MacPageTitle(title: "Channels")
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 130, maximum: 160), spacing: 20, alignment: .top)], spacing: 24) {
                            ForEach(channels, id: \.id) { channel in cell(channel) }
                        }
                        .padding(.horizontal, VideoMetrics.side)
                    }
                } else {
                    List(channels, id: \.id) { channel in
                        if let id = channel.id {
                            NavigationLink(value: Route.channel(id: id, name: channel.name)) {
                                HStack(spacing: 12) {
                                    ChannelAvatar(avatar: channel.avatar, size: 40)
                                    Text(channel.name).font(.scaled(.body).weight(.medium))
                                }
                            }
                        }
                    }
                    .listStyle(.plain)
                    .refreshable { await app.loadSubscribedChannels() }
                }
            } else if app.subscribedChannels == nil {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView("No Subscriptions", systemImage: "person.2",
                                       description: Text("Channels you subscribe to appear here."))
            }
        }
        .navigationTitle("Channels")
        .task { if app.subscribedChannels == nil { await app.loadSubscribedChannels() } }
    }

    @ViewBuilder
    private func cell(_ channel: ChannelRef) -> some View {
        if let id = channel.id {
            NavigationLink(value: Route.channel(id: id, name: channel.name)) {
                VStack(spacing: 8) {
                    ChannelAvatar(avatar: channel.avatar, size: 96)
                    Text(channel.name)
                        .font(.scaled(.subheadline).weight(.medium))
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
    }
}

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
    @State private var order = Order.saved
    /// The videos to summarize once the listener has confirmed who reads them.
    @State private var confirming: [Video]?

    private var systemImage: String { playlistId == "WL" ? "clock" : "hand.thumbsup" }

    enum Order: String, CaseIterable, Identifiable {
        case saved = "Date Saved", title = "Title", topic = "Group by Topic"
        var id: String { rawValue }
    }

    var body: some View {
        Group {
            if Platform.isMac {
                MacPage {
                    MacPageTitle(title: title) {
                        Button("Refresh", systemImage: "arrow.clockwise") { Task { await load() } }
                            .labelStyle(.iconOnly)
                            .keyboardShortcut("r", modifiers: .command)
                    }
                    content
                }
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) { content }
                        .padding(.vertical, 8)
                }
                .refreshable { await load() }
                .safeAreaInset(edge: .bottom) { DigestProgressBar() }
                .animation(.smooth, value: app.digests.isRunning)
                .toolbar { sortMenu }
                .confirmationDialog("Summarize \(confirming?.count ?? 0) video\(confirming?.count == 1 ? "" : "s")?",
                                    isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }),
                                    titleVisibility: .visible, presenting: confirming) { videos in
                    Button("Summarize") { app.digests.summarize(videos, app: app) }
                } message: { _ in
                    let provider = app.settings.aiProvider
                    Text(provider.isCloud ? "Their transcripts are sent to \(provider.title), which may count against your plan."
                                          : "\(provider.title) reads their transcripts on this device.")
                }
            }
        }
        .navigationTitle(title)
        .task { await load() }
        .task(id: app.library.directory) { await app.digests.load(app.library.directory) }
    }

    @ToolbarContentBuilder
    private var sortMenu: some ToolbarContent {
        if let page = state.value, !page.videos.isEmpty {
            ToolbarItem {
                Menu {
                    Picker("Order", selection: $order) {
                        ForEach(Order.allCases) { Text($0.rawValue).tag($0) }
                    }
                    let ready = app.digests.ready(in: shown(page.videos))
                    if !ready.isEmpty {
                        Divider()
                        Button("Summarize \(ready.count) More", systemImage: "sparkles") { confirming = ready }
                    }
                } label: {
                    Label("Sort", systemImage: "arrow.up.arrow.down")
                }
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch state {
        case .loading:
            list(Video.placeholders, digests: false).loadingPlaceholder()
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
            list(shown(page.videos))
            if page.continuation != nil {
                LoadMoreTrigger { await loadMore() }
            }
        }
    }

    @ViewBuilder
    private func list(_ videos: [Video], digests: Bool = true) -> some View {
        if Platform.isMac {
            VideoCardGrid(videos: videos)
        } else {
            ForEach(sections(videos, digests: digests), id: \.title) { section in
                if section.title.isEmpty == false {
                    Text(section.title)
                        .font(.scaled(.subheadline).weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, VideoMetrics.side)
                        .padding(.top, 6)
                }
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

    /// The videos in the chosen order; by topic, a heading for each subject (the largest first,
    /// "Other" and what has no summary yet last).
    private func sections(_ videos: [Video], digests: Bool) -> [(title: String, videos: [Video])] {
        guard digests else { return [("", videos)] }
        switch order {
        case .saved: return [("", videos)]
        case .title: return [("", videos.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending })]
        case .topic:
            var groups: [String: [Video]] = [:]
            for video in videos {
                var topic = "Not Summarized"
                if case .summary(let digest) = app.digests.status(video) { topic = digest.topic }
                groups[topic, default: []].append(video)
            }
            let last = ["Other", "Not Summarized"]
            return groups.keys
                .sorted { a, b in
                    let (la, lb) = (last.firstIndex(of: a), last.firstIndex(of: b))
                    if la != nil || lb != nil { return (la ?? -1) < (lb ?? -1) }
                    return (groups[a]!.count, b) > (groups[b]!.count, a)
                }
                .map { ("\($0) · \(groups[$0]!.count)", groups[$0]!) }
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

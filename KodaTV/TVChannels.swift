import KodaCore
import SwiftUI

/// A channel's picture in a circle, its initial where there is none.
struct TVChannelAvatar: View {
    let channel: ChannelRef
    var size: CGFloat

    var body: some View {
        ZStack {
            Circle().fill(.white.opacity(0.12))
            if let avatar = channel.avatar {
                AsyncImage(url: avatar.url(pixels: Int(size * 2))) { $0.resizable().scaledToFill() } placeholder: { initial }
                    .frame(width: size, height: size)
                    .clipShape(.circle)
            } else {
                initial
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private var initial: some View {
        Text(channel.name.prefix(1).uppercased()).font(.system(size: size * 0.4, weight: .semibold, design: .rounded))
    }
}

/// A subscribed channel as a circle with its name, a star on the favorites; it opens the channel.
struct TVChannelTile: View {
    let channel: ChannelRef
    let id: String
    var size: CGFloat = 180
    var inSearch = false
    @Environment(TVModel.self) private var model

    var body: some View {
        let isFavorite = model.library.isFavoriteChannel(id)
        Group {
            if inSearch {
                Button { model.searchScreen = .channel(channel, id: id) } label: { label(isFavorite) }
            } else {
                NavigationLink { TVChannelPage(channel: channel, id: id) } label: { label(isFavorite) }
            }
        }
        .buttonStyle(.borderless)
        .buttonBorderShape(.circle)
        .accessibilityLabel(channel.name)
        .accessibilityValue(isFavorite ? "Favorite" : "")
    }

    @ViewBuilder private func label(_ isFavorite: Bool) -> some View {
        TVChannelAvatar(channel: channel, size: size)
            .hoverEffect(.highlight)
        HStack(spacing: 8) {
            if isFavorite { Image(systemName: "star.fill").font(.tv(.caption2)) }
            Text(channel.name).lineLimit(1)
        }
        .font(.tv(.caption))
        .frame(width: size + 40)
    }
}

/// The subscribed channels in a row, favorites first, then those that posted last, with the way to all.
struct TVChannelStrip: View {
    let channels: [ChannelRef]
    /// The subscriptions feed, which says who posted last.
    let feed: [Video]
    @Environment(TVModel.self) private var model

    var body: some View {
        let recent = ChannelRef.byLatestUpload(channels, feed: feed)
        let ordered = recent.filter { model.library.isFavoriteChannel($0.id) } + recent.filter { !model.library.isFavoriteChannel($0.id) }
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 30) {
                NavigationLink { TVChannelsPage() } label: {
                    ZStack {
                        Circle().fill(.white.opacity(0.12))
                        Image(systemName: "square.grid.2x2").font(.tv(.title3))
                    }
                    .frame(width: 180, height: 180)
                    .hoverEffect(.highlight)
                    Text("All Channels").font(.tv(.caption)).lineLimit(1).frame(width: 220)
                }
                .buttonStyle(.borderless)
                .buttonBorderShape(.circle)
                ForEach(ordered.prefix(24), id: \.self) { channel in
                    if let id = channel.id { TVChannelTile(channel: channel, id: id) }
                }
            }
            .padding(.vertical, 30)
        }
        .scrollClipDisabled()
        .focusSection()
    }
}

/// Every subscribed channel: the favorites, then A to Z.
struct TVChannelsPage: View {
    @Environment(TVModel.self) private var model
    @State private var isLoading = true

    private let columns = Array(repeating: GridItem(.fixed(220), spacing: 50, alignment: .top), count: 6)

    var body: some View {
        let kept = model.subscriptions.flatMap { $0.profile == model.roster.activeID ? $0.channels : nil } ?? []
        let groups = ChannelRef.directory(kept, favorites: model.library.favoriteChannels)
        let favorites = groups.filter { $0.letter == ChannelRef.favoritesLetter }.flatMap(\.channels)
        let others = groups.filter { $0.letter != ChannelRef.favoritesLetter }.flatMap(\.channels)
        TVScrollPage(title: "Channels") {
            if !model.roster.active.isSignedIn {
                TVStatus(message: "Sign in to YouTube from your iPhone to see your channels here.")
            } else if groups.isEmpty {
                TVStatus(message: isLoading ? nil : "Your channels couldn't be read. Check your connection.") { Task { await load() } }
            } else {
                LazyVGrid(columns: columns, alignment: .leading, spacing: 40) {
                    if !favorites.isEmpty { section("Favorites", favorites) }
                    if !others.isEmpty { section("A to Z", others) }
                }
                .padding(.horizontal, 60).padding(.vertical, 30)
            }
        }
        .task { await load() }
    }

    private func section(_ title: String, _ channels: [ChannelRef]) -> some View {
        Section {
            ForEach(channels, id: \.self) { channel in
                if let id = channel.id { TVChannelTile(channel: channel, id: id) }
            }
        } header: {
            Text(title).font(.tv(.title3)).fontWeight(.semibold)
                .padding(.top, 20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
        }
    }

    private func load() async {
        isLoading = true
        await model.loadSubscriptions()
        isLoading = false
    }
}

/// The channel a video is from, on the video's page: it opens the channel.
struct TVChannelLink: View {
    let channel: ChannelRef
    let id: String
    let subscribers: String?
    @Environment(TVModel.self) private var model

    var body: some View {
        Button { model.pageScreen = .channel(channel, id: id) } label: {
            HStack(spacing: 20) {
                TVChannelAvatar(channel: channel, size: 72)
                VStack(alignment: .leading, spacing: 2) {
                    Text(channel.name).font(.tv(.callout)).fontWeight(.medium).lineLimit(1)
                    if let subscribers { Text(subscribers).font(.tv(.caption2)).foregroundStyle(.secondary).lineLimit(1) }
                }
                Image(systemName: "chevron.right").font(.tv(.caption2)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
        .buttonStyle(.card)
        .accessibilityLabel("Channel: \(channel.name)")
    }
}

/// A channel: who it is, Subscribe and Favorite, and its videos, a page at a time.
struct TVChannelPage: View {
    let channel: ChannelRef
    let id: String
    @Environment(TVModel.self) private var model
    @State private var page: ChannelPage?
    @State private var failure: String?
    /// Another tab or order is on its way; the videos dim rather than vanish.
    @State private var isSwitching = false
    @State private var isLoadingMore = false
    @State private var sorting = false

    private let columns = Array(repeating: GridItem(.fixed(TVTheme.cardWidth), spacing: 40, alignment: .top), count: 4)

    /// The page's own name and picture once it is read; a card's channel can lack the picture.
    private var shown: ChannelRef { page?.channel.ref ?? channel }

    private var details: String {
        [page?.channel.handle, page?.channel.subscribers, page?.videoCount].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: " · ")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 40) {
                if let banner = page?.banner {
                    Color.white.opacity(0.08)
                        .frame(height: 260)
                        .overlay { AsyncImage(url: banner.url(pixels: 1920)) { $0.resizable().scaledToFill() } placeholder: { Color.clear } }
                        .clipShape(.rect(cornerRadius: 24, style: .continuous))
                        .accessibilityHidden(true)
                }
                header
                actions
                if let page {
                    videos(page.videos.videos)
                } else {
                    TVStatus(message: failure) { Task { await load() } }
                }
            }
            .padding(.horizontal, 60).padding(.vertical, 30)
        }
        .task { if page == nil { await load() } }
        .task { await model.loadSubscriptions() }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 36) {
            TVChannelAvatar(channel: shown, size: 160)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 14) {
                    Text(shown.name).font(.tv(.title2)).fontWeight(.semibold).lineLimit(1)
                    if page?.isVerified == true {
                        Image(systemName: "checkmark.seal.fill").font(.tv(.callout)).foregroundStyle(.secondary).accessibilityLabel("Verified")
                    }
                }
                Text(details).font(.tv(.callout)).foregroundStyle(.secondary)
                if let text = page?.description, !text.isEmpty {
                    Text(text).font(.tv(.caption)).foregroundStyle(.secondary).lineLimit(2).frame(maxWidth: 1300, alignment: .leading)
                }
            }
        }
    }

    private var actions: some View {
        let library = model.library
        let isFavorite = library.isFavoriteChannel(id)
        let isHidden = library.isHidden(channel: shown)
        return HStack(spacing: 24) {
            TVSubscribeButton(channel: shown, pageSubscribed: page?.isSubscribed)
            Button { library.toggleFavoriteChannel(id) } label: {
                Label(isFavorite ? "Favorite" : "Add to Favorites", systemImage: isFavorite ? "star.fill" : "star").lineLimit(1).fixedSize()
            }
            Button { if isHidden { library.unhide(channel: shown) } else { library.hide(channel: shown) } } label: {
                Label(isHidden ? "Suggest Again" : "Not Interested", systemImage: isHidden ? "hand.thumbsup" : "hand.thumbsdown").lineLimit(1).fixedSize()
            }
            if let page {
                if page.tabs.count > 1, let other = page.tabs.first(where: { $0.kind != page.tab }) {
                    Button { Task { await open(other) } } label: {
                        Label("Show \(other.kind.title)", systemImage: other.kind == .live ? "dot.radiowaves.left.and.right" : "play.rectangle").lineLimit(1).fixedSize()
                    }
                }
                if page.sorts.count > 1 {
                    Button { sorting = true } label: {
                        Label(page.sorts.first(where: \.isSelected)?.title ?? "Sort", systemImage: "arrow.up.arrow.down").lineLimit(1).fixedSize()
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .focusSection()
        .tvDialogs {
            $0.confirmationDialog("Sort Videos", isPresented: $sorting, titleVisibility: .visible) {
                ForEach(page?.sorts ?? []) { sort in
                    Button(sort.isSelected ? "\(sort.title) ✓" : sort.title) { Task { await order(by: sort) } }
                }
                Button("Cancel", role: .cancel) {}
            }
        }
    }

    @ViewBuilder private func videos(_ videos: [Video]) -> some View {
        if videos.isEmpty {
            TVStatus(message: "Nothing here yet.")
        } else {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 40) {
                ForEach(videos) { video in
                    // The channel is known here; when it came out says more.
                    TVVideoCard(video: video, caption: [video.views, video.published].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: " · "))
                        .onAppear { if video.id == videos.last?.id { Task { await loadMore() } } }
                }
            }
            .opacity(isSwitching ? 0.4 : 1)
            .focusSection()
            if isLoadingMore { ProgressView().frame(maxWidth: .infinity) }
        }
    }

    private func load() async {
        failure = nil
        do {
            page = try await model.music.channel(id)
        } catch is CancellationError {
        } catch {
            failure = error.localizedDescription
        }
    }

    private func open(_ tab: ChannelTab) async {
        guard !isSwitching else { return }
        isSwitching = true
        defer { isSwitching = false }
        guard let loaded = try? await model.music.channel(id, tab: tab) else { return }
        page?.tab = loaded.tab
        page?.sorts = loaded.sorts
        page?.videos = loaded.videos
    }

    private func order(by sort: ChannelSort) async {
        guard !sort.isSelected, !isSwitching else { return }
        isSwitching = true
        defer { isSwitching = false }
        guard let sorted = try? await model.music.channelVideos(sortedBy: sort, channel: shown) else { return }
        page?.videos = sorted.videos
        // YouTube sends the orders again with the chosen one marked; where it doesn't, it is marked here.
        page?.sorts = sorted.sorts.isEmpty
            ? page?.sorts.map { var other = $0; other.isSelected = other.id == sort.id; return other } ?? [] : sorted.sorts
    }

    private func loadMore() async {
        guard !isLoadingMore, !isSwitching, let token = page?.videos.continuation else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        guard let more = try? await model.music.moreVideos(token, from: .browse), page?.videos.continuation == token else { return }
        let known = Set(page?.videos.videos.map(\.id) ?? []), ref = shown
        page?.videos.videos += more.videos.filter { !known.contains($0.id) }.map { video in
            var video = video
            if video.channel == nil { video.channel = ref }
            return video
        }
        page?.videos.continuation = more.continuation
    }
}

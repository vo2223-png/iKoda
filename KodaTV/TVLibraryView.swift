import KodaCore
import SwiftUI

/// What was watched on this Apple TV, the videos with a summary, and the moments saved from transcripts.
struct TVLibraryView: View {
    @Environment(TVModel.self) private var model
    @State private var summarized: [Video] = []
    @State private var playing: TVPlayRequest?
    @State private var account = Account()
    @State private var isAmbient = false

    /// What the active profile's YouTube account keeps, read when the page opens.
    private struct Account {
        var watchLater: [Video] = []
        var liked: [Video] = []
        var playlists: [VideoPlaylistSummary] = []
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    if model.library.watched.isEmpty, summarized.isEmpty, model.library.savedMoments.isEmpty {
                        TVStatus(message: "Videos you watch here, summaries you write and moments you save from a transcript collect in your Library.")
                    }
                    if !ambientItems.isEmpty {
                        // As wide as the page, so Down from the tab bar lands on it wherever the focus was.
                        HStack {
                            Button("Ambient", systemImage: "sparkles.tv") { isAmbient = true }
                            Spacer(minLength: 0)
                        }
                        .padding(.leading, 8)
                        .focusSection()
                    }
                    if !model.library.videoPlaylists.isEmpty { kodaPlaylists }
                    if !account.watchLater.isEmpty { TVShelfRow(title: "Watch Later", videos: account.watchLater) }
                    if !account.liked.isEmpty { TVShelfRow(title: "Liked Videos", videos: account.liked) }
                    if !account.playlists.isEmpty { playlists }
                    if !model.library.watched.isEmpty {
                        TVShelfRow(title: "History", videos: Array(model.library.watched.prefix(40)))
                    }
                    if !summarized.isEmpty {
                        TVShelfRow(title: "Summaries", videos: summarized,
                                   captions: Dictionary(uniqueKeysWithValues: summarized.compactMap { video in
                                       model.digests[video.id].map { (video.id, $0.topic) }
                                   }))
                    }
                    if !model.library.savedMoments.isEmpty { moments }
                }
                .padding(.horizontal, 60)
            }
            .navigationDestination(for: VideoPlaylistSummary.self) { TVPlaylistPage(playlist: $0) }
            .navigationDestination(for: VideoPlaylist.self) { TVKodaPlaylistPage(playlist: $0) }
            .fullScreenCover(item: $playing) { TVPlayerScreen(request: $0) }
            .fullScreenCover(isPresented: $isAmbient) { TVAmbientView(items: ambientItems) }
        }
        .task(id: model.digests.count) { summarized = await model.summarizedVideos() }
        .task(id: model.roster.activeID) { await loadAccount() }
    }

    /// What the ambient screen shows: the moments saved and the main points of the summaries kept.
    private var ambientItems: [TVAmbientView.Item] {
        var items = model.library.savedMoments.map {
            TVAmbientView.Item(id: $0.id.uuidString, video: $0.video, start: $0.start, text: $0.quote, label: "Saved moment")
        }
        for video in summarized {
            for point in model.digests[video.id]?.points ?? [] {
                items.append(.init(id: "\(video.id)@\(point.start)", video: video, start: point.start, text: point.text, label: "Key point"))
            }
        }
        return items
    }

    private func loadAccount() async {
        account = Account()
        guard model.hasAccount else { return }
        let music = model.music
        async let later = try? await music.videoPlaylist("WL").videos.videos
        async let liked = try? await music.videoPlaylist("LL").videos.videos
        async let playlists = try? await music.savedPlaylists()
        let found = Account(watchLater: await later ?? [], liked: await liked ?? [], playlists: await playlists ?? [])
        guard !Task.isCancelled else { return }
        account = found
    }

    /// The playlists made in Koda on the iPhone or Mac, which pairing brings over.
    private var kodaPlaylists: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Playlists Made in Koda").font(.title3).fontWeight(.semibold).padding(.leading, 8)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 40) {
                    ForEach(model.library.videoPlaylists) { playlist in
                        NavigationLink(value: playlist) {
                            VStack(alignment: .leading, spacing: 8) {
                                Image(systemName: "rectangle.stack.fill").font(.title2).foregroundStyle(.secondary)
                                Text(playlist.name).font(.callout).fontWeight(.medium).lineLimit(2, reservesSpace: true)
                                    .multilineTextAlignment(.leading)
                                Text(playlist.videos.count == 1 ? "1 video" : "\(playlist.videos.count) videos").font(.caption).foregroundStyle(.secondary)
                            }
                            .padding(24)
                            .frame(width: TVTheme.cardWidth, alignment: .leading)
                        }
                        .buttonStyle(.card)
                    }
                }
                .padding(.vertical, 30).padding(.horizontal, 8)
            }
            .scrollClipDisabled()
        }
    }

    private var playlists: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Playlists").font(.title3).fontWeight(.semibold).padding(.leading, 8)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 40) {
                    ForEach(account.playlists) { playlist in
                        NavigationLink(value: playlist) {
                            VStack(alignment: .leading, spacing: 8) {
                                Image(systemName: "music.note.list").font(.title2).foregroundStyle(.secondary)
                                Text(playlist.title).font(.callout).fontWeight(.medium).lineLimit(2, reservesSpace: true)
                                    .multilineTextAlignment(.leading)
                                if let count = playlist.count { Text(count).font(.caption).foregroundStyle(.secondary) }
                            }
                            .padding(24)
                            .frame(width: TVTheme.cardWidth, alignment: .leading)
                        }
                        .buttonStyle(.card)
                    }
                }
                .padding(.vertical, 30).padding(.horizontal, 8)
            }
            .scrollClipDisabled()
        }
    }

    private var moments: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Saved Moments").font(.title3).fontWeight(.semibold).padding(.leading, 8)
            VStack(spacing: 14) {
                ForEach(model.library.savedMoments.prefix(30)) { moment in
                    Button { playing = TVPlayRequest(video: moment.video, start: moment.start) } label: {
                        HStack(alignment: .top, spacing: 30) {
                            TVThumbnail(video: moment.video).frame(width: 260)
                            VStack(alignment: .leading, spacing: 6) {
                                Text("“\(moment.quote)”").font(.callout).lineLimit(3).multilineTextAlignment(.leading)
                                Text("\(moment.video.title) · \(clock(moment.start))").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.card)
                }
            }
            .padding(.vertical, 20)
        }
    }
}

/// The videos in one of the account's playlists.
struct TVPlaylistPage: View {
    let playlist: VideoPlaylistSummary
    @Environment(TVModel.self) private var model
    @State private var videos: [Video] = []
    @State private var failure: String?
    @State private var isLoading = true

    private let columns = Array(repeating: GridItem(.fixed(TVTheme.cardWidth), spacing: 40, alignment: .top), count: 4)

    var body: some View {
        ScrollView {
            if videos.isEmpty {
                TVStatus(message: isLoading ? nil : failure ?? "This playlist has no videos.") { Task { await load() } }
            } else {
                TVPlayAllButton(videos: videos)
                LazyVGrid(columns: columns, alignment: .leading, spacing: 40) {
                    ForEach(videos) { TVVideoCard(video: $0) }
                }
                .padding(.horizontal, 60).padding(.vertical, 30)
            }
        }
        .navigationTitle(playlist.title)
        .task { await load() }
    }

    private func load() async {
        isLoading = true
        failure = nil
        defer { isLoading = false }
        do {
            videos = try await model.music.videoPlaylist(playlist.id).videos.videos
        } catch {
            failure = error.localizedDescription
        }
    }
}

/// A playlist made in Koda: its videos, with Play All.
struct TVKodaPlaylistPage: View {
    let playlist: VideoPlaylist
    @Environment(TVModel.self) private var model

    private let columns = Array(repeating: GridItem(.fixed(TVTheme.cardWidth), spacing: 40, alignment: .top), count: 4)

    /// The playlist as it is now, so a sync that changes it shows here.
    private var videos: [Video] { model.library.videoPlaylist(playlist.id)?.videos ?? playlist.videos }

    var body: some View {
        ScrollView {
            if videos.isEmpty {
                TVStatus(message: "This playlist has no videos.")
            } else {
                TVPlayAllButton(videos: videos)
                LazyVGrid(columns: columns, alignment: .leading, spacing: 40) {
                    ForEach(videos) { TVVideoCard(video: $0) }
                }
                .padding(.horizontal, 60).padding(.vertical, 30)
            }
        }
        .navigationTitle(playlist.name)
    }
}

/// Starts a playlist from its first video; each video that ends is followed by the next.
struct TVPlayAllButton: View {
    let videos: [Video]
    @Environment(TVModel.self) private var model

    var body: some View {
        HStack {
            Button { model.playRequest = TVPlayRequest(playlist: videos) } label: {
                Label("Play All", systemImage: "play.fill")
            }
            Spacer()
        }
        .padding(.horizontal, 60).padding(.top, 20)
    }
}

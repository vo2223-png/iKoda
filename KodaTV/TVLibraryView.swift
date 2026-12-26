import KodaCore
import SwiftUI

/// What was watched on this Apple TV, the videos with a summary, and the moments saved from transcripts.
struct TVLibraryView: View {
    @Environment(TVModel.self) private var model
    @State private var summarized: [Video] = []
    @State private var playing: TVPlayRequest?
    @State private var account = Account()
    @State private var isAmbient = false
    /// The history an iPhone brought in from YouTube and sent when pairing.
    @State private var archive: HistoryArchive?

    /// What the active profile's YouTube account keeps, read when the page opens.
    private struct Account {
        var watchLater: [Video] = []
        var liked: [Video] = []
        var playlists: [VideoPlaylistSummary] = []
        var profile: UUID?
    }

    /// Read again for another profile, and after a change made here.
    private struct Reading: Hashable {
        let profile: UUID
        let edits: Int
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    if model.library.watched.isEmpty, summarized.isEmpty, model.library.savedMoments.isEmpty {
                        TVStatus(message: "Videos you watch here, summaries you write and moments you save from a transcript collect in your Library.")
                    }
                    places
                    TVSmartListsRow()
                    if !model.library.videoPlaylists.isEmpty { kodaPlaylists }
                    let later = account.watchLater.filter { !model.library.isSetAside($0.id) }
                    if !later.isEmpty { TVShelfRow(title: "Watch Later", videos: later) }
                    if !account.liked.isEmpty { TVShelfRow(title: "Liked Videos", videos: account.liked) }
                    if !account.playlists.isEmpty { TVPlaylistRow(title: "Playlists", playlists: account.playlists) }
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
            .navigationDestination(for: VideoPlaylist.self) { TVKodaPlaylistPage(playlist: $0) }
            .fullScreenCover(item: $playing) { TVPlayerScreen(request: $0) }
            .fullScreenCover(isPresented: $isAmbient) { TVAmbientView(items: ambientItems) }
        }
        .task(id: model.digests.count) {
            summarized = await model.summarizedVideos()
            await model.reloadReadVideos()
        }
        .task(id: model.roster.activeID) {
            let folder = model.profileFolder
            archive = await Task.detached(priority: .utility) { HistoryArchive.load(from: folder) }.value
        }
        .task(id: Reading(profile: model.roster.activeID, edits: model.accountChanges.edits)) { await loadAccount() }
    }

    /// The Library's own pages. As wide as the page, so Down from the tab bar lands on it wherever the focus was.
    private var places: some View {
        HStack(spacing: 24) {
            if !model.library.watched.isEmpty {
                NavigationLink { TVHistoryPage() } label: { Label("History", systemImage: "clock") }
                NavigationLink { TVInsightsPage() } label: { Label("Insights", systemImage: "chart.bar") }
            }
            NavigationLink { TVChannelsPage() } label: { Label("Channels", systemImage: "person.2") }
            if !model.library.setAside.isEmpty {
                NavigationLink { TVSetAsidePage() } label: { Label("Set Aside", systemImage: "archivebox") }
            }
            if let archive, !archive.entries.isEmpty {
                NavigationLink { TVEarlierPage(archive: archive) } label: { Label("Earlier on YouTube", systemImage: "clock.arrow.circlepath") }
            }
            if !ambientItems.isEmpty { Button("Ambient", systemImage: "sparkles.tv") { isAmbient = true } }
            Spacer(minLength: 0)
        }
        .lineLimit(1)
        .padding(.leading, 8)
        .focusSection()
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
        let profile = model.roster.activeID
        // What was read stays up while the same profile's is read again.
        if account.profile != profile { account = Account() }
        guard model.hasAccount else { return }
        let music = model.music
        async let later = model.loadWatchLater()
        async let liked = try? await music.videoPlaylist("LL").videos.videos
        async let playlists = try? await music.savedPlaylists()
        let found = Account(watchLater: await later ?? [], liked: await liked ?? [], playlists: await playlists ?? [], profile: profile)
        guard !Task.isCancelled else { return }
        account = found
    }

    /// The playlists made in Koda on the iPhone or Mac, which pairing brings over.
    private var kodaPlaylists: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Playlists Made in Koda").font(.tv(.title3)).fontWeight(.semibold).padding(.leading, 8)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 40) {
                    ForEach(model.library.videoPlaylists) { playlist in
                        NavigationLink(value: playlist) {
                            VStack(alignment: .leading, spacing: 8) {
                                Image(systemName: "rectangle.stack.fill").font(.tv(.title2)).foregroundStyle(.secondary)
                                Text(playlist.name).font(.tv(.callout)).fontWeight(.medium).lineLimit(2, reservesSpace: true)
                                    .multilineTextAlignment(.leading)
                                Text(playlist.videos.count == 1 ? "1 video" : "\(playlist.videos.count) videos").font(.tv(.caption)).foregroundStyle(.secondary)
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
            .focusSection()
        }
    }

    private var moments: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Saved Moments").font(.tv(.title3)).fontWeight(.semibold).padding(.leading, 8)
            VStack(spacing: 14) {
                ForEach(model.library.savedMoments.prefix(30)) { moment in
                    Button { playing = TVPlayRequest(video: moment.video, start: moment.start) } label: {
                        HStack(alignment: .top, spacing: 30) {
                            TVThumbnail(video: moment.video).frame(width: 260)
                            VStack(alignment: .leading, spacing: 6) {
                                Text("“\(moment.quote)”").font(.tv(.callout)).lineLimit(3).multilineTextAlignment(.leading)
                                Text("\(moment.video.title) · \(clock(moment.start))").font(.tv(.caption)).foregroundStyle(.secondary).lineLimit(1)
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
    /// One the account keeps, so its videos can be taken out.
    var isOwn = true
    @Environment(TVModel.self) private var model
    @State private var videos: [Video] = []
    @State private var failure: String?
    @State private var isLoading = true
    @State private var refused = false

    var body: some View {
        TVScrollPage(title: playlist.title) {
            if videos.isEmpty {
                TVStatus(message: isLoading ? nil : failure ?? "This playlist has no videos.") { Task { await load() } }
            } else {
                TVVideoGrid(videos: videos, playsAll: true, removal: isOwn ? TVRemoval(action: remove) : nil)
            }
        }
        .accountFailure($refused, "Only playlists you made yourself can be changed. If this one is yours, check your connection and try again.")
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

    /// Off the page at once, and back in its place if YouTube refuses.
    private func remove(_ video: Video) {
        guard let index = videos.firstIndex(where: { $0.id == video.id }) else { return }
        videos.remove(at: index)
        Task {
            guard await !model.setVideo(video, inPlaylist: playlist.id, false) else { return }
            videos.insert(video, at: min(index, videos.count))
            refused = true
        }
    }
}

/// A playlist made in Koda.
struct TVKodaPlaylistPage: View {
    let playlist: VideoPlaylist
    @Environment(TVModel.self) private var model

    /// The playlist as it is now, so a sync that changes it shows here.
    private var videos: [Video] { model.library.videoPlaylist(playlist.id)?.videos ?? playlist.videos }

    var body: some View {
        TVScrollPage(title: playlist.name) {
            if videos.isEmpty {
                TVEmptyPage(message: "This playlist has no videos.")
            } else {
                TVVideoGrid(videos: videos, playsAll: true, removal: TVRemoval { model.library.remove(videoId: $0.id, fromVideoPlaylist: playlist.id) })
            }
        }
    }
}

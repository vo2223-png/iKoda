import KodaCore
import SwiftUI

/// What the active profile did on its YouTube account from this Apple TV since the app opened. YouTube's
/// pages are kept for ten minutes, so what was done here wins over what a page still says.
struct TVAccountChanges {
    var subscribed: [String: Bool] = [:]
    var ratings: [String: LikeStatus] = [:]
    var watchLater: [String: Bool] = [:]
    /// The videos in Watch Later when it was last read.
    var savedForLater: Set<String> = []
    /// Moves with every change to a list of videos, so the Library reads them again.
    var edits = 0
}

/// What the signed-in account does from the sofa: subscribe, like, Watch Later and playlists. Each is
/// true once YouTube took it; nothing is shown as done before that is known.
extension TVModel {
    func isSubscribed(to channel: ChannelRef, page: Bool?) -> Bool {
        if let id = channel.id, let changed = accountChanges.subscribed[id] { return changed }
        if let page { return page }
        guard let subscriptions, subscriptions.profile == roster.activeID else { return false }
        return subscriptions.channels.contains { $0.isSame(as: channel) }
    }

    func setSubscribed(to channel: ChannelRef, _ on: Bool) async -> Bool {
        guard let id = channel.id else { return false }
        return await change { try await $0.setSubscribed(channelId: id, subscribed: on) } then: {
            accountChanges.subscribed[id] = on
            // The list decides what goes in the history and fills the Channels page.
            guard let kept = subscriptions, kept.profile == roster.activeID else { return }
            let others = kept.channels.filter { !$0.isSame(as: channel) }
            subscriptions = (kept.profile, on ? others + [channel] : others)
        }
    }

    func rate(_ video: Video, _ status: LikeStatus) async -> Bool {
        let id = video.id
        return await change { try await $0.rate(videoId: id, status) } then: {
            accountChanges.ratings[id] = status
            accountChanges.edits += 1
        }
    }

    func isInWatchLater(_ video: Video) -> Bool {
        accountChanges.watchLater[video.id] ?? accountChanges.savedForLater.contains(video.id)
    }

    func setWatchLater(_ video: Video, _ saved: Bool) async -> Bool {
        let id = video.id
        return await change { try await $0.setWatchLater(videoId: id, saved: saved) } then: {
            accountChanges.watchLater[id] = saved
            accountChanges.edits += 1
        }
    }

    /// Reads Watch Later, newest first; nil when it couldn't be.
    func loadWatchLater() async -> [Video]? {
        let profile = roster.activeID
        guard let videos = await asAccount({ try await $0.videoPlaylist("WL").videos.videos }), roster.activeID == profile else { return nil }
        accountChanges.savedForLater = Set(videos.map(\.id))
        return videos
    }

    /// Puts the video in one of the account's own playlists, or takes every copy of it out. YouTube
    /// refuses a playlist the account only saved.
    func setVideo(_ video: Video, inPlaylist playlistId: String, _ isIn: Bool) async -> Bool {
        let id = video.id
        return await change {
            if isIn {
                try await $0.addToPlaylist(playlistId: playlistId, videoIds: [id])
            } else {
                try await $0.removeFromVideoPlaylist(playlistId: playlistId, videoId: id)
            }
        } then: {
            accountChanges.edits += 1
        }
    }

    /// Sends one change and records it, unless another profile was chosen meanwhile.
    private func change(_ write: @escaping @Sendable (YouTubeMusic) async throws -> Void, then record: () -> Void) async -> Bool {
        let profile = roster.activeID
        guard await asAccount({ try await write($0); return true }) == true else { return false }
        if roster.activeID == profile { record() }
        return true
    }
}

extension View {
    /// Says that a change didn't reach the account.
    func accountFailure(_ isPresented: Binding<Bool>, _ message: String = "Check your connection and try again.") -> some View {
        tvDialogs {
            $0.alert("YouTube Didn't Take It", isPresented: isPresented) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(message)
            }
        }
    }
}

/// Subscribe or Subscribed, for the signed-in account; nothing without one.
struct TVSubscribeButton: View {
    let channel: ChannelRef
    let pageSubscribed: Bool?
    @Environment(TVModel.self) private var model
    /// What was just chosen, shown until YouTube answers. The button stays enabled meanwhile: a
    /// disabled one would throw the remote's focus elsewhere.
    @State private var sending: Bool?
    @State private var confirms = false
    @State private var failed = false

    var body: some View {
        if model.hasAccount, channel.id != nil {
            let isSubscribed = sending ?? model.isSubscribed(to: channel, page: pageSubscribed)
            Button { if isSubscribed { confirms = true } else { send(true) } } label: {
                Label(isSubscribed ? "Subscribed" : "Subscribe", systemImage: isSubscribed ? "checkmark" : "plus").lineLimit(1).fixedSize()
            }
            .tvDialogs {
                $0.confirmationDialog("Unsubscribe from \(channel.name)?", isPresented: $confirms, titleVisibility: .visible) {
                    Button("Unsubscribe", role: .destructive) { send(false) }
                    Button("Cancel", role: .cancel) {}
                }
            }
            .accountFailure($failed)
        }
    }

    private func send(_ on: Bool) {
        guard sending == nil else { return }
        sending = on
        Task {
            failed = await !model.setSubscribed(to: channel, on)
            sending = nil
        }
    }
}

/// Like with its count, for the signed-in account; choosing it again takes the like back.
struct TVLikeButton: View {
    let video: Video
    let page: WatchPage
    @Environment(TVModel.self) private var model
    @State private var sending: LikeStatus?
    @State private var failed = false

    var body: some View {
        if model.hasAccount {
            let isLiked = (sending ?? model.accountChanges.ratings[video.id] ?? page.likeStatus) == .like
            Button { send(isLiked ? .indifferent : .like) } label: {
                Label(page.likeCounts[isLiked ? .like : .indifferent] ?? "Like", systemImage: isLiked ? "hand.thumbsup.fill" : "hand.thumbsup")
                    .lineLimit(1).fixedSize()
            }
            .accessibilityLabel("Like")
            .accessibilityAddTraits(isLiked ? .isSelected : [])
            .accountFailure($failed)
        }
    }

    private func send(_ status: LikeStatus) {
        guard sending == nil else { return }
        sending = status
        Task {
            failed = await !model.rate(video, status)
            sending = nil
        }
    }
}

/// Where a video can be saved: Watch Later and the account's own playlists, and the ones made in Koda.
/// A check marks each that holds it; choosing one adds the video or takes it out.
struct TVSaveView: View {
    let video: Video
    @Environment(TVModel.self) private var model
    /// Nil where YouTube couldn't be asked.
    @State private var playlists: [EditablePlaylist]? = []
    @State private var isLoading = true
    /// The rows waiting for YouTube's answer.
    @State private var sending: Set<String> = []
    @State private var failed = false

    var body: some View {
        List {
            if model.hasAccount {
                Section("YouTube") {
                    row("Watch Later", id: "WL", isIn: model.isInWatchLater(video)) {
                        let saves = !model.isInWatchLater(video)
                        send("WL") { await model.setWatchLater(video, saves) }
                    }
                    ForEach(playlists ?? []) { playlist in
                        row(playlist.title, id: playlist.id, isIn: playlist.containsSongs == true) { toggle(playlist) }
                    }
                    if isLoading { ProgressView() } else if playlists == nil {
                        Text("Your YouTube playlists couldn't be read.").foregroundStyle(.secondary)
                    }
                }
            }
            Section {
                row("Set Aside", id: "aside", isIn: model.library.isSetAside(video.id)) {
                    if model.library.isSetAside(video.id) { model.library.restore(setAside: video.id) } else { model.library.setAside(video) }
                }
            } footer: {
                Text("Out of the Watch Later row and the smart lists, and kept in your Library under Set Aside.").foregroundStyle(.secondary)
            }
            if !model.library.videoPlaylists.isEmpty {
                Section("Made in Koda") {
                    ForEach(model.library.videoPlaylists) { playlist in
                        row(playlist.name, id: playlist.id.uuidString, isIn: model.library.isInVideoPlaylist(video.id, playlist.id)) {
                            model.library.toggle(video, inVideoPlaylist: playlist.id)
                        }
                    }
                }
            }
        }
        .navigationTitle("Save to…")
        .accountFailure($failed)
        .task {
            async let later: [Video]? = model.loadWatchLater()
            let id = video.id
            playlists = await model.asAccount { try await $0.editablePlaylists(for: [id]) }
            _ = await later
            isLoading = false
        }
    }

    private func row(_ title: String, id: String, isIn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).lineLimit(1)
                Spacer()
                if sending.contains(id) { ProgressView() } else if isIn { Image(systemName: "checkmark") }
            }
        }
        .accessibilityAddTraits(isIn ? .isSelected : [])
    }

    private func toggle(_ playlist: EditablePlaylist) {
        let adds = playlist.containsSongs != true
        send(playlist.id) {
            guard await model.setVideo(video, inPlaylist: playlist.id, adds) else { return false }
            if let index = playlists?.firstIndex(where: { $0.id == playlist.id }) { playlists?[index].containsSongs = adds }
            return true
        }
    }

    private func send(_ id: String, _ write: @escaping () async -> Bool) {
        guard sending.insert(id).inserted else { return }
        Task {
            if await !write() { failed = true }
            sending.remove(id)
        }
    }
}

import KodaCore
import SwiftUI

/// A playlist about to be named: with the video that starts it, from a video's menu, or none, from Playlists.
struct PlaylistDraft: Identifiable {
    let id = UUID()
    var video: Video?
}

/// A video's menu item for the playlists made in Koda: tick the ones it's in, or start a new one.
struct AddToVideoPlaylistMenu: View {
    let video: Video
    @Environment(AppModel.self) private var app
    @Environment(Library.self) private var library

    var body: some View {
        if !video.id.hasPrefix("placeholder") {
            Menu("Add to Playlist", systemImage: "text.badge.plus") {
                Button("New Playlist…", systemImage: "plus") { app.playlistDraft = PlaylistDraft(video: video) }
                if !library.videoPlaylists.isEmpty { Divider() }
                ForEach(library.videoPlaylists) { playlist in
                    Button {
                        library.toggle(video, inVideoPlaylist: playlist.id)
                    } label: {
                        if library.isInVideoPlaylist(video.id, playlist.id) {
                            Label(playlist.name, systemImage: "checkmark")
                        } else {
                            Text(playlist.name)
                        }
                    }
                }
            }
        }
    }
}

extension View {
    /// The name prompt for a new playlist of videos, shown over whatever page asked for it.
    func newVideoPlaylistAlert(app: AppModel, library: Library) -> some View {
        modifier(NewVideoPlaylistAlert(app: app, library: library))
    }
}

private struct NewVideoPlaylistAlert: ViewModifier {
    let app: AppModel
    let library: Library
    @State private var name = ""

    func body(content: Content) -> some View {
        content.alert("New Playlist", isPresented: Binding(get: { app.playlistDraft != nil },
                                                           set: { if !$0 { app.playlistDraft = nil } })) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) { name = "" }
            Button("Create") {
                let playlist = library.createVideoPlaylist(named: name, videos: app.playlistDraft?.video.map { [$0] } ?? [])
                name = ""
                if app.playlistDraft?.video == nil { app.open(.kodaVideoPlaylist(playlist.id)) }
            }
        } message: {
            if let video = app.playlistDraft?.video { Text("“\(video.title)” will be its first video.") }
        }
    }
}

/// A playlist made in Koda: its videos in the order chosen, to play through, reorder or take out of.
struct KodaVideoPlaylistView: View {
    let id: UUID
    @Environment(AppModel.self) private var app
    @Environment(Library.self) private var library
    @State private var renaming = false
    @State private var newName = ""
    @State private var confirmsDelete = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            if let playlist = library.videoPlaylist(id) {
                if Platform.isMac {
                    MacPage {
                        MacPageTitle(title: playlist.name, subtitle: Self.count(playlist)) {
                            if !playlist.videos.isEmpty {
                                Button("Play All", systemImage: "play.fill") { playAll(playlist) }
                            }
                            menu(playlist).labelStyle(.iconOnly)
                        }
                        if playlist.videos.isEmpty { empty } else {
                            VideoCardGrid(videos: playlist.videos, remove: { library.remove(videoId: $0.id, fromVideoPlaylist: id) },
                                          showsMarks: true)
                        }
                    }
                } else {
                    list(playlist)
                }
            } else {
                ContentUnavailableView("Playlist Not Found", systemImage: "list.bullet.rectangle")
            }
        }
        .navigationTitle(library.videoPlaylist(id)?.name ?? "Playlist")
        .alert("Rename Playlist", isPresented: $renaming) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Rename") { library.renameVideoPlaylist(id, to: newName) }
        }
        .confirmationDialog("Delete this playlist?", isPresented: $confirmsDelete, titleVisibility: .visible) {
            Button("Delete Playlist", role: .destructive) {
                library.deleteVideoPlaylist(id)
                dismiss()
            }
        } message: {
            Text("The videos stay wherever else you saved them.")
        }
    }

    private static func count(_ playlist: VideoPlaylist) -> String {
        playlist.videos.count == 1 ? "1 video" : "\(playlist.videos.count) videos"
    }

    private var empty: some View {
        ContentUnavailableView("No Videos Yet", systemImage: "text.badge.plus",
                               description: Text("Open a video's menu and choose Add to Playlist."))
            .frame(maxWidth: .infinity, minHeight: 320)
    }

    private func list(_ playlist: VideoPlaylist) -> some View {
        List {
            if playlist.videos.isEmpty { empty.listRowBackground(Color.clear) }
            ForEach(playlist.videos) { video in
                NavigationLink(value: Route.video(video)) { VideoRow(video: video, showsMark: true) }
                    .videoMenu(video) {
                        Button("Remove from Playlist", systemImage: "minus.circle", role: .destructive) {
                            library.remove(videoId: video.id, fromVideoPlaylist: id)
                        }
                    }
                    .listRowBackground(Color.clear)
            }
            .onDelete { offsets in
                for index in offsets { library.remove(videoId: playlist.videos[index].id, fromVideoPlaylist: id) }
            }
            .onMove { library.moveVideos(fromOffsets: $0, toOffset: $1, inVideoPlaylist: id) }
        }
        .listStyle(.plain)
        .toolbar {
            #if os(iOS)
            ToolbarItem(placement: .topBarTrailing) { EditButton().disabled(playlist.videos.count < 2) }
            #endif
            ToolbarItem { menu(playlist) }
        }
    }

    private func menu(_ playlist: VideoPlaylist) -> some View {
        Menu("Playlist", systemImage: "ellipsis.circle") {
            if !playlist.videos.isEmpty {
                Button("Play All", systemImage: "play.fill") { playAll(playlist) }
            }
            Button("Rename…", systemImage: "pencil") {
                newName = playlist.name
                renaming = true
            }
            Divider()
            Button("Delete Playlist…", systemImage: "trash", role: .destructive) { confirmsDelete = true }
        }
    }

    /// The first video now and the rest queued behind it.
    private func playAll(_ playlist: VideoPlaylist) {
        guard let first = playlist.videos.first else { return }
        app.videos.play(first)
        for video in playlist.videos.dropFirst() { app.videos.queueLast(video) }
        app.open(.video(first))
    }
}

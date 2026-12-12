import KodaCore
import SwiftUI

/// The songs, artists, videos and channels the listener asked Koda to suggest less (`NotInterestedMenu`,
/// and Not Interested on a video), each with a way back. They stay out of Home, mixes, radio, autoplay
/// and Up Next; what is picked by hand plays.
struct SuggestLessView: View {
    @Environment(Library.self) private var library

    var body: some View {
        let hidden = library.notInterested
        Form {
            if !hidden.artists.isEmpty {
                Section("Artists") {
                    ForEach(hidden.artists, id: \.self) { artist in
                        Text(artist.name)
                            .swipeActions {
                                Button("Suggest Again", systemImage: "hand.thumbsup") {
                                    withAnimation { library.unhide(artist: artist) }
                                }
                                .tint(.accentColor)
                            }
                    }
                }
            }
            if !hidden.channels.isEmpty {
                Section("Channels") {
                    ForEach(hidden.channels, id: \.self) { channel in
                        HStack(spacing: 12) {
                            if let avatar = channel.avatar { ArtworkView(artwork: avatar, size: 32, cornerRadius: 16) }
                            Text(channel.name)
                        }
                        .swipeActions {
                            Button("Suggest Again", systemImage: "hand.thumbsup") {
                                withAnimation { library.unhide(channel: channel) }
                            }
                            .tint(.accentColor)
                        }
                    }
                }
            }
            if !hidden.videos.isEmpty {
                Section("Videos") {
                    ForEach(hidden.videos) { video in
                        HStack(spacing: 12) {
                            AsyncImage(url: video.thumbnailURL) { $0.resizable().aspectRatio(16 / 9, contentMode: .fill) } placeholder: { Rectangle().fill(.quaternary) }
                                .frame(width: 64, height: 36)
                                .clipShape(.rect(cornerRadius: 6, style: .continuous))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(video.title).lineLimit(2)
                                if let channel = video.channel { Text(channel.name).font(.scaled(.subheadline)).foregroundStyle(.secondary).lineLimit(1) }
                            }
                        }
                        .swipeActions {
                            Button("Suggest Again", systemImage: "hand.thumbsup") {
                                withAnimation { library.unhide(video) }
                            }
                            .tint(.accentColor)
                        }
                    }
                }
            }
            if !hidden.songs.isEmpty {
                Section("Songs") {
                    ForEach(hidden.songs) { song in
                        HStack(spacing: 12) {
                            ArtworkView(artwork: song.artwork, size: 40, cornerRadius: 6)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(song.title).lineLimit(1)
                                Text(song.artistLine).font(.scaled(.subheadline)).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        .swipeActions {
                            Button("Suggest Again", systemImage: "hand.thumbsup") {
                                withAnimation { library.unhide(song) }
                            }
                            .tint(.accentColor)
                        }
                    }
                }
            }
        }
        .overlay {
            if hidden.isEmpty {
                ContentUnavailableView("Nothing Here", systemImage: "hand.thumbsdown",
                                       description: Text("Choose Suggest Less on a song, or Not Interested on a video, to keep it, or its artist or channel, out of Home, mixes, radio, autoplay and Up Next."))
            }
        }
        .navigationTitle("Suggest Less")
    }
}

/// The Mac's Settings list of the same, in the History & Privacy pane.
struct MacSuggestLessGroup: View {
    @Environment(Library.self) private var library

    var body: some View {
        let hidden = library.notInterested
        MacSettingsGroup(title: "Suggest less",
                         footer: hidden.isEmpty
                             ? "Choose Suggest Less on a song, or Not Interested on a video, to keep it, or its artist or channel, out of Home, mixes, radio, autoplay and Up Next."
                             : "Kept out of Home, mixes, radio, autoplay and Up Next. What you pick yourself still plays.") {
            ForEach(hidden.artists, id: \.self) { artist in
                MacSettingsRow(title: artist.name, detail: "Artist") {
                    Button("Suggest Again") { library.unhide(artist: artist) }
                }
            }
            ForEach(hidden.channels, id: \.self) { channel in
                MacSettingsRow(title: channel.name, detail: "Channel") {
                    Button("Suggest Again") { library.unhide(channel: channel) }
                }
            }
            ForEach(hidden.videos) { video in
                MacSettingsRow(title: video.title, detail: video.channel?.name ?? "Video") {
                    Button("Suggest Again") { library.unhide(video) }
                }
            }
            ForEach(hidden.songs) { song in
                MacSettingsRow(title: song.title, detail: song.artistLine) {
                    Button("Suggest Again") { library.unhide(song) }
                }
            }
            if hidden.isEmpty {
                MacSettingsRow(title: "Nothing here yet") { EmptyView() }
            }
        }
    }
}

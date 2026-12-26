import KodaCore
import SwiftUI

/// What selecting a card does while a list is being edited, and how the button that starts it reads.
struct TVRemoval {
    var title = "Remove Videos"
    var hint = "Select a video to take it out."
    var symbol = "minus.circle"
    let action: (Video) -> Void
}

/// Videos as a grid: Play All starts from the first, each followed by the next, and the removal button
/// turns selecting a card into taking it out.
struct TVVideoGrid: View {
    let videos: [Video]
    var playsAll = false
    var removal: TVRemoval?
    @Environment(TVModel.self) private var model
    @State private var isEditing = false
    @FocusState private var focused: String?

    static let columns = Array(repeating: GridItem(.fixed(TVTheme.cardWidth), spacing: 40, alignment: .top), count: 4)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if playsAll || removal != nil {
                HStack(spacing: 24) {
                    if playsAll {
                        Button { model.playRequest = TVPlayRequest(playlist: videos) } label: { Label("Play All", systemImage: "play.fill") }
                    }
                    if let removal {
                        Button { isEditing.toggle() } label: {
                            Label(isEditing ? "Done" : removal.title, systemImage: isEditing ? "checkmark" : removal.symbol).lineLimit(1).fixedSize()
                        }
                        if isEditing { Text(removal.hint).font(.tv(.callout)).foregroundStyle(.secondary) }
                    }
                    Spacer()
                }
                .padding(.horizontal, 60).padding(.top, 20)
                .focusSection()
            }
            LazyVGrid(columns: Self.columns, alignment: .leading, spacing: 40) {
                ForEach(videos) { video in
                    TVVideoCard(video: video, remove: isEditing ? { takeOut(video) } : nil, removeSymbol: (removal?.symbol ?? "minus.circle") + ".fill")
                        .focused($focused, equals: video.id)
                }
            }
            .padding(.horizontal, 60).padding(.vertical, 30)
        }
    }

    /// The focus goes to the card that takes its place, or nothing would have it.
    private func takeOut(_ video: Video) {
        let index = videos.firstIndex { $0.id == video.id } ?? 0
        let rest = videos.filter { $0.id != video.id }
        removal?.action(video)
        focused = rest.isEmpty ? nil : rest[min(index, rest.count - 1)].id
    }
}

/// YouTube playlists as a row of cards, each opening its videos.
struct TVPlaylistRow: View {
    let title: String
    let playlists: [VideoPlaylistSummary]
    /// In Search they are anyone's, and open over the tabs.
    var inSearch = false
    @Environment(TVModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(title).font(.tv(.title3)).fontWeight(.semibold).padding(.leading, 8)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 40) {
                    ForEach(playlists) { playlist in
                        Group {
                            if inSearch {
                                Button { model.searchScreen = .playlist(playlist) } label: { label(playlist) }
                            } else {
                                NavigationLink { TVPlaylistPage(playlist: playlist) } label: { label(playlist) }
                            }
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

    private func label(_ playlist: VideoPlaylistSummary) -> some View {
        TVPlaylistLabel(title: playlist.title, count: playlist.count, picture: playlist.thumbnail?.url)
    }
}

/// A playlist's card: its picture, name and how many videos it holds.
struct TVPlaylistLabel: View {
    let title: String
    let count: String?
    let picture: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.white.opacity(0.08)
                // Sized outright: left to fit, a row can offer less height and narrow the picture.
                .frame(width: TVTheme.cardWidth, height: TVTheme.cardWidth * 9 / 16)
                .overlay {
                    // The icon stands in while the picture loads, and for a playlist with none.
                    AsyncImage(url: picture) { $0.resizable().scaledToFill() } placeholder: {
                        Image(systemName: "play.square.stack").font(.tv(.title2)).foregroundStyle(.secondary)
                    }
                }
                .clipShape(.rect(cornerRadius: 12, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.tv(.callout)).fontWeight(.medium).lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.leading)
                Text(count ?? " ").font(.tv(.caption)).foregroundStyle(.secondary)
            }
            .padding(20)
        }
        .frame(width: TVTheme.cardWidth, alignment: .leading)
    }
}

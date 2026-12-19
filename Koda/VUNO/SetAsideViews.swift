import KodaCore
import SwiftUI

/// Home's "From your library": videos kept a while ago and never watched, each with its summary, a
/// few different ones each day. Made from what's already on the device; it fetches nothing.
struct ResurfacedShelf: View {
    @Environment(AppModel.self) private var app
    @Environment(Library.self) private var library

    var body: some View {
        let videos = app.readVideos.resurfaced
        if !videos.isEmpty {
            if Platform.isMac {
                MacShelf(title: "From Your Library", subtitle: "Kept a while ago, not watched yet") { cards(videos, width: CGFloat(280).scaled) }
            } else {
                ShelfView(title: "From Your Library", strapline: "Kept a while ago, not watched yet") { cards(videos, width: 240) }
            }
        }
    }

    private func cards(_ videos: [Video], width: CGFloat) -> some View {
        ForEach(videos) { video in
            VStack(alignment: .leading, spacing: 8) {
                NavigationLink(value: Route.video(video)) {
                    VideoCard(video: video, width: width, showsChannel: false)
                }
                .buttonStyle(.plain)
                DigestText(video: video).lineLimit(2)
            }
            .frame(width: width)
            .videoMenu(video) {
                Button("Set Aside", systemImage: "archivebox") { withAnimation(.smooth) { library.setAside(video) } }
            }
        }
    }
}

/// Watch Later's videos put out of the way: not deleted, and one tap from coming back.
struct SetAsideView: View {
    @Environment(Library.self) private var library

    var body: some View {
        Group {
            if library.setAside.isEmpty {
                ContentUnavailableView("Nothing Set Aside", systemImage: "archivebox",
                                       description: Text("A video you set aside leaves Watch Later and Home, and waits here."))
            } else if Platform.isMac {
                MacPage {
                    MacPageTitle(title: "Set Aside", subtitle: "\(library.setAside.count) videos")
                    VideoCardGrid(videos: library.setAside.map(\.video))
                }
            } else {
                List {
                    ForEach(library.setAside) { item in
                        NavigationLink(value: Route.video(item.video)) { VideoRow(video: item.video) }
                            .videoMenu(item.video)
                            .listRowBackground(Color.clear)
                            .swipeActions(edge: .trailing) {
                                Button("Put Back", systemImage: "arrow.uturn.backward") { withAnimation(.smooth) { library.restore(setAside: item.id) } }
                                    .tint(.accentColor)
                            }
                    }
                }
                .listStyle(.plain)
            }
        }
        .navigationTitle("Set Aside")
    }
}

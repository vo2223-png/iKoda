import KodaCore
import SwiftUI

/// Home: what was left unfinished here, videos like the last one watched, then a few subjects.
/// Signed out, YouTube sends no Home of its own, so it is built from searches, as on the iPhone.
struct TVHomeView: View {
    private struct Shelf: Identifiable {
        let title: String
        let videos: [Video]
        var id: String { title }
    }

    private static let subjects = [
        ("Popular this week", "popular videos this week"),
        ("Science and learning", "science explained"),
        ("Documentaries", "full documentary"),
        ("News", "news today"),
    ]

    @Environment(TVModel.self) private var model
    @State private var shelves: [Shelf] = []
    @State private var failure: String?
    @State private var isLoading = true

    private var unfinished: [Video] {
        model.library.watched.filter { model.resumePoint(of: $0) != nil }.prefix(12).map { $0 }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    if !unfinished.isEmpty { TVShelfRow(title: "Continue Watching", videos: unfinished) }
                    ForEach(shelves) { shelf in
                        // Filtered as it is shown, so Not Interested takes a video away at once.
                        let offered = model.library.offerable(shelf.videos)
                        if !offered.isEmpty { TVShelfRow(title: shelf.title, videos: offered) }
                    }
                    if shelves.isEmpty { TVStatus(message: isLoading ? nil : failure) { Task { await load() } } }
                }
                .padding(.horizontal, 60)
            }
        }
        .task(id: model.roster.activeID) { await load() }
    }

    private func load() async {
        isLoading = true
        failure = nil
        defer { isLoading = false }
        var queries = Self.subjects.map { (title: $0.0, query: $0.1, seed: String?.none) }
        if let last = model.library.watched.first(where: { !$0.title.isEmpty && !model.library.isHidden($0) }) {
            queries.insert((title: "More like \(last.title)", query: "", seed: last.id), at: 0)
        }
        let music = model.music
        // The account's own Home leads when there is one; the rest is built as when signed out.
        async let recommended: [Video] = model.hasAccount ? ((try? await music.videoHome().videos) ?? []) : []
        var built = await withTaskGroup(of: (Int, Shelf?).self) { group in
            for (index, item) in queries.enumerated() {
                group.addTask {
                    let videos: [Video]
                    if let seed = item.seed {
                        videos = (try? await music.watchPage(seed).related.videos) ?? []
                    } else {
                        videos = (try? await music.searchVideos(item.query).videos.videos) ?? []
                    }
                    return (index, videos.isEmpty ? nil : Shelf(title: item.title, videos: videos))
                }
            }
            var byIndex: [Int: Shelf] = [:]
            for await (index, shelf) in group { if let shelf { byIndex[index] = shelf } }
            return byIndex.keys.sorted().compactMap { byIndex[$0] }
        }
        let account = await recommended
        if !account.isEmpty { built.insert(Shelf(title: "Recommended for \(model.activeProfile.displayName)", videos: account), at: 0) }
        if built.isEmpty {
            failure = "Couldn't reach YouTube. Check your connection."
        } else {
            shelves = built
        }
    }
}

import KodaCore
import SwiftUI

struct TVSearchView: View {
    @Environment(TVModel.self) private var model
    @State private var query = ""
    @State private var results: [Video] = []
    @State private var submitted: String?
    @State private var isSearching = false
    @State private var failure: String?

    private let columns = Array(repeating: GridItem(.fixed(TVTheme.cardWidth), spacing: 40, alignment: .top), count: 4)

    var body: some View {
        NavigationStack {
            ScrollView {
                if results.isEmpty {
                    TVStatus(message: isSearching ? nil : failure ?? (submitted == nil ? "Search YouTube for a video or a subject." : "Nothing found for “\(submitted ?? "")”."))
                } else {
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 40) {
                        ForEach(results) { TVVideoCard(video: $0) }
                    }
                    .padding(.horizontal, 60).padding(.vertical, 30)
                }
            }
            .navigationDestination(for: Video.self) { TVVideoPage(video: $0) }
        }
        .searchable(text: $query, prompt: "Search videos")
        .onSubmit(of: .search) { Task { await search() } }
    }

    private func search() async {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        isSearching = true
        failure = nil
        submitted = text
        defer { isSearching = false }
        do {
            results = try await model.music.searchVideos(text).videos.videos
        } catch {
            results = []
            failure = error.localizedDescription
        }
    }
}

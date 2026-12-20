import KodaCore
import SwiftUI

struct TVSearchView: View {
    @Environment(TVModel.self) private var model
    @State private var query = ""
    @State private var results: [Video] = []
    /// The videos opened on this Apple TV whose words hold the search, with the moments that do.
    @State private var hits: [TranscriptIndex.Hit] = []
    @State private var playing: TVPlayRequest?
    @State private var submitted: String?
    @State private var isSearching = false
    @State private var failure: String?

    private let columns = Array(repeating: GridItem(.fixed(TVTheme.cardWidth), spacing: 40, alignment: .top), count: 4)

    var body: some View {
        NavigationStack {
            ScrollView {
                if !hits.isEmpty { inYourVideos }
                if results.isEmpty {
                    if hits.isEmpty {
                        TVStatus(message: isSearching ? nil : failure ?? (submitted == nil ? "Search YouTube for a video or a subject." : "Nothing found for “\(submitted ?? "")”."))
                    }
                } else {
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 40) {
                        ForEach(results) { TVVideoCard(video: $0) }
                    }
                    .padding(.horizontal, 60).padding(.vertical, 30)
                }
            }
            .fullScreenCover(item: $playing) { TVPlayerScreen(request: $0) }
        }
        .searchable(text: $query, prompt: "Search videos")
        .onSubmit(of: .search) { Task { await search() } }
    }

    /// Above YouTube's results: what was said, in the videos whose transcripts were opened here.
    private var inYourVideos: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label("In Your Videos", systemImage: "text.magnifyingglass").font(.title3).fontWeight(.semibold).padding(.leading, 8)
            ForEach(hits.prefix(6)) { hit in
                VStack(alignment: .leading, spacing: 10) {
                    Text(hit.video.title).font(.callout).fontWeight(.medium).lineLimit(1)
                    ForEach(hit.passages, id: \.self) { passage in
                        Button { playing = TVPlayRequest(video: hit.video, start: passage.start) } label: {
                            HStack(alignment: .top, spacing: 30) {
                                Text(clock(passage.start)).monospacedDigit().foregroundStyle(.secondary).frame(width: 100, alignment: .leading)
                                Text(passage.text).lineLimit(2).multilineTextAlignment(.leading)
                                Spacer(minLength: 0)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.card)
                    }
                }
            }
        }
        .padding(.horizontal, 60).padding(.top, 30)
    }

    private func search() async {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        isSearching = true
        failure = nil
        submitted = text
        defer { isSearching = false }
        let folder = model.directory
        hits = await Task.detached(priority: .userInitiated) { TranscriptIndex.search(text, in: folder) }.value
        do {
            results = try await model.music.searchVideos(text).videos.videos
        } catch {
            results = []
            failure = error.localizedDescription
        }
    }
}

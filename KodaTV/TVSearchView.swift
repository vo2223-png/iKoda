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
        // The tvOS keyboard has no Search key, so results follow the typing, once it pauses.
        // A change of text cancels the wait, and with it the search that was about to start.
        .task(id: query) {
            guard trimmed.count >= 2 else { return clear() }
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            await search()
        }
        .onSubmit(of: .search) { Task { await search() } }
    }

    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func clear() {
        results = []
        hits = []
        submitted = nil
        failure = nil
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
        let text = trimmed
        guard !text.isEmpty, text != submitted || results.isEmpty else { return }
        isSearching = true
        failure = nil
        submitted = text
        defer { isSearching = false }
        let folder = model.directory
        let found = await Task.detached(priority: .userInitiated) { TranscriptIndex.search(text, in: folder) }.value
        guard text == trimmed else { return }
        hits = found
        do {
            let videos = try await model.music.searchVideos(text).videos.videos
            guard text == trimmed else { return }
            results = videos
        } catch {
            guard text == trimmed else { return }
            results = []
            failure = error.localizedDescription
        }
    }
}

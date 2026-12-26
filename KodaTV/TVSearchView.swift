import KodaCore
import SwiftUI

/// Search: what was said in the listener's own videos, then YouTube's channels, playlists and videos,
/// narrowed by the same filters as on the iPhone.
struct TVSearchView: View {
    private struct Request: Hashable {
        var text = ""
        var filters = VideoSearchFilters()
    }

    @Environment(TVModel.self) private var model
    @State private var query = ""
    @State private var filters = VideoSearchFilters()
    @State private var results: VideoSearchResults?
    /// The videos opened on this Apple TV whose words hold the search, with the moments that do.
    @State private var hits: [TranscriptIndex.Hit] = []
    /// The search the results are for.
    @State private var done: Request?
    @State private var isSearching = false
    @State private var isLoadingMore = false
    @State private var failure: String?

    private var request: Request { Request(text: query.trimmingCharacters(in: .whitespacesAndNewlines), filters: filters) }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                if done != nil { filterBar }
                if !hits.isEmpty { inYourVideos }
                if let results, !results.isEmpty {
                    if !results.channels.isEmpty { channels(results.channels) }
                    if !results.playlists.isEmpty {
                        TVPlaylistRow(title: "Playlists", playlists: results.playlists, inSearch: true)
                    }
                    if !results.videos.videos.isEmpty { videos(results.videos.videos) }
                } else if hits.isEmpty || failure != nil {
                    TVStatus(message: isSearching ? nil : failure ?? (done.map { "Nothing found for “\($0.text)”." } ?? "Search YouTube for a video, a channel or a playlist."))
                }
            }
            .padding(.horizontal, 60).padding(.vertical, 20)
        }
        // Not in a navigation stack: the field drops letters inside one.
        .searchable(text: $query, prompt: "Videos, channels and playlists")
        .onChange(of: model.typedSearch, initial: true) {
            guard let typed = model.typedSearch else { return }
            query = typed
            model.typedSearch = nil
        }
        // The tvOS keyboard has no Search key, so results follow the typing, once it pauses.
        // A change of text cancels the wait, and with it the search that was about to start.
        .task(id: request) {
            guard request.text.count >= 2 else { return clear() }
            if request.text != done?.text { try? await Task.sleep(for: .milliseconds(500)) }
            guard !Task.isCancelled else { return }
            await search()
        }
        .onSubmit(of: .search) { Task { await search() } }
    }

    private func clear() {
        results = nil
        hits = []
        done = nil
        failure = nil
    }

    // MARK: Results

    private var filterBar: some View {
        HStack(spacing: 24) {
            menu("Type", \.type, VideoSearchFilters.ResultType.allCases, any: "All Results", title: \.title)
            menu("Upload Date", \.uploadDate, VideoSearchFilters.UploadDate.allCases, any: "Any Time", title: \.title)
            menu("Length", \.length, [.underFourMinutes, .fourToTwentyMinutes, .overTwentyMinutes], any: "Any Length", title: \.title)
            Menu(filters.sort == .viewCount ? "View Count" : "Relevance", systemImage: "arrow.up.arrow.down") {
                Picker("Sort By", selection: $filters.sort) {
                    Text("Relevance").tag(VideoSearchFilters.Sort.relevance)
                    Text("View Count").tag(VideoSearchFilters.Sort.viewCount)
                }
            }
            if !filters.isEmpty { Button("Clear") { filters = VideoSearchFilters() } }
            Spacer(minLength: 0)
        }
        .font(.tv(.callout))
        .lineLimit(1)
        .focusSection()
    }

    private func menu<Value: Hashable>(_ label: String, _ key: WritableKeyPath<VideoSearchFilters, Value?>, _ options: [Value],
                                       any: String, title: KeyPath<Value, String>) -> some View {
        Menu(filters[keyPath: key]?[keyPath: title] ?? any) {
            Picker(label, selection: Binding(get: { filters[keyPath: key] }, set: { filters[keyPath: key] = $0 })) {
                Text(any).tag(Value?.none)
                ForEach(options, id: \.self) { Text($0[keyPath: title]).tag(Optional($0)) }
            }
        }
        .accessibilityLabel(label)
        .accessibilityValue(filters[keyPath: key]?[keyPath: title] ?? any)
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.tv(.title3)).fontWeight(.semibold).padding(.leading, 8).accessibilityAddTraits(.isHeader)
    }

    private func channels(_ channels: [ChannelSummary]) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            heading("Channels")
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 30) {
                    ForEach(channels) { TVChannelTile(channel: $0.ref, id: $0.id, inSearch: true) }
                }
                .padding(.vertical, 20)
            }
            .scrollClipDisabled()
            .focusSection()
        }
    }

    private func videos(_ videos: [Video]) -> some View {
        VStack(alignment: .leading, spacing: 30) {
            heading("Videos")
            LazyVGrid(columns: TVVideoGrid.columns, alignment: .leading, spacing: 40) {
                ForEach(videos) { video in
                    TVVideoCard(video: video)
                        .onAppear { if video.id == videos.last?.id { Task { await more() } } }
                }
            }
            if isLoadingMore { ProgressView().frame(maxWidth: .infinity) }
        }
    }

    /// Above YouTube's results: what was said, in the videos whose transcripts were opened here.
    private var inYourVideos: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label("In Your Videos", systemImage: "text.magnifyingglass").font(.tv(.title3)).fontWeight(.semibold).padding(.leading, 8)
            ForEach(hits.prefix(6)) { hit in
                VStack(alignment: .leading, spacing: 10) {
                    Text(hit.video.title).font(.tv(.callout)).fontWeight(.medium).lineLimit(1)
                    ForEach(hit.passages, id: \.self) { passage in
                        Button { model.playRequest = TVPlayRequest(video: hit.video, start: passage.start) } label: {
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
    }

    // MARK: Searching

    private func search() async {
        let asked = request
        guard !asked.text.isEmpty, asked != done || results == nil else { return }
        isSearching = true
        failure = nil
        defer { isSearching = false }
        let folder = model.directory
        let found = await Task.detached(priority: .userInitiated) { TranscriptIndex.search(asked.text, in: folder) }.value
        guard asked == request else { return }
        hits = found
        do {
            let answer = try await model.music.searchVideos(asked.text, filters: asked.filters)
            guard asked == request else { return }
            results = answer
        } catch {
            guard asked == request, !Task.isCancelled else { return }
            results = nil
            failure = error.localizedDescription
        }
        done = asked
    }

    private func more() async {
        guard !isLoadingMore, let token = results?.videos.continuation, let asked = done else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        guard let page = try? await model.music.moreVideos(token, from: .search), asked == done, results?.videos.continuation == token else { return }
        let known = Set(results?.videos.videos.map(\.id) ?? [])
        results?.videos.videos += page.videos.filter { !known.contains($0.id) }
        results?.videos.continuation = page.continuation
    }
}

private extension VideoSearchResults {
    var isEmpty: Bool { channels.isEmpty && playlists.isEmpty && videos.videos.isEmpty }
}

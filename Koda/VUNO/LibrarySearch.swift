import KodaCore
import SwiftUI

/// What the Library's search box shows: the videos kept about, the words spoken in them, and the
/// moments saved, all from what is already on the device.
struct LibraryVideoSearchResults: View {
    let query: String
    @Environment(AppModel.self) private var app
    @Environment(Library.self) private var library
    @State private var hits: [TranscriptIndex.Hit] = []

    var body: some View {
        let videos = VideoLibrarySearch.videos(matching: query, in: app.readVideos.videos, digests: app.digests.digests)
        let moments = VideoLibrarySearch.moments(matching: query, in: library.savedMoments)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                if !hits.isEmpty { TranscriptHitsSection(hits: hits, query: query) }
                if !moments.isEmpty {
                    section("Saved Moments") {
                        ForEach(moments.prefix(8)) { moment in
                            Button { app.play(moment.video, at: moment.start) } label: {
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text(VideoScrubber.format(moment.start)).font(.scaled(.caption).monospacedDigit().weight(.medium)).foregroundStyle(.tint)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(moment.quote).font(.scaled(.footnote)).lineLimit(2).multilineTextAlignment(.leading)
                                        Text(moment.video.title).font(.scaled(.caption)).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                if !videos.isEmpty {
                    section("Videos") {
                        ForEach(videos) { video in
                            NavigationLink(value: Route.video(video)) {
                                VStack(alignment: .leading, spacing: 8) {
                                    VideoRow(video: video, showsMark: true).fixedSize(horizontal: false, vertical: true)
                                    DigestText(video: video)
                                }
                            }
                            .buttonStyle(.plain)
                            .videoMenu(video)
                        }
                    }
                }
                if hits.isEmpty, moments.isEmpty, videos.isEmpty {
                    ContentUnavailableView.search(text: query).frame(maxWidth: .infinity, minHeight: 320)
                }
            }
            .padding(.vertical, 8)
        }
        .scrollDismissesKeyboard(.immediately)
        .task(id: query) {
            // A pause after the last key, so a word being typed isn't searched letter by letter.
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            hits = await app.transcriptHits(for: query)
        }
        .task { await app.readVideos.reload(library: library) }
        .digestsLoaded()
    }

    private func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.scaled(.headline))
            content()
        }
        .padding(.horizontal, VideoMetrics.side)
    }
}

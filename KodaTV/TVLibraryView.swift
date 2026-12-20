import KodaCore
import SwiftUI

/// What was watched on this Apple TV, the videos with a summary, and the moments saved from transcripts.
struct TVLibraryView: View {
    @Environment(TVModel.self) private var model
    @State private var summarized: [Video] = []
    @State private var playing: TVPlayRequest?

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    if model.library.watched.isEmpty, summarized.isEmpty, model.library.savedMoments.isEmpty {
                        TVStatus(message: "Videos you watch here, summaries you write and moments you save from a transcript collect in your Library.")
                    }
                    if !model.library.watched.isEmpty {
                        TVShelfRow(title: "History", videos: Array(model.library.watched.prefix(40)))
                    }
                    if !summarized.isEmpty {
                        TVShelfRow(title: "Summaries", videos: summarized,
                                   captions: Dictionary(uniqueKeysWithValues: summarized.compactMap { video in
                                       model.digests[video.id].map { (video.id, $0.topic) }
                                   }))
                    }
                    if !model.library.savedMoments.isEmpty { moments }
                }
                .padding(.horizontal, 60)
            }
            .navigationDestination(for: Video.self) { TVVideoPage(video: $0) }
            .fullScreenCover(item: $playing) { TVPlayerScreen(request: $0) }
        }
        .task(id: model.digests.count) { summarized = await model.summarizedVideos() }
    }

    private var moments: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Saved Moments").font(.title3).fontWeight(.semibold).padding(.leading, 8)
            VStack(spacing: 14) {
                ForEach(model.library.savedMoments.prefix(30)) { moment in
                    Button { playing = TVPlayRequest(video: moment.video, start: moment.start) } label: {
                        HStack(alignment: .top, spacing: 30) {
                            TVThumbnail(video: moment.video).frame(width: 260)
                            VStack(alignment: .leading, spacing: 6) {
                                Text("“\(moment.quote)”").font(.callout).lineLimit(3).multilineTextAlignment(.leading)
                                Text("\(moment.video.title) · \(clock(moment.start))").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.card)
                }
            }
            .padding(.vertical, 20)
        }
    }
}

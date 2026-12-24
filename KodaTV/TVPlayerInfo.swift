import KodaCore
import SwiftUI
import UIKit

/// The tabs of the player's Info panel, which the remote opens with a swipe down: the summary and its
/// main points, and Ask about the moment. Each is a SwiftUI view on the player's own panel, so the video
/// keeps playing behind it. The transcript has a sheet of its own (`TVTranscriptSheet`).
@MainActor
enum TVPlayerInfo {
    static func panels(video: Video, model: TVModel, control: TVPlayerControl) -> [UIViewController] {
        [
            panel("Summary", TVInfoSummary(video: video, control: control).environment(model)),
            panel("Ask", TVAskView(video: video, control: control).environment(model)),
        ]
    }

    private static func panel(_ title: String, _ content: some View) -> UIViewController {
        // The video plays behind the panel, so it gets a dark backing to stay readable over a bright picture.
        let host = UIHostingController(rootView: content.frame(maxWidth: .infinity, maxHeight: .infinity).background(.black.opacity(0.8)))
        host.title = title
        host.view.backgroundColor = .clear
        host.preferredContentSize = CGSize(width: 0, height: 440)
        return host
    }
}

/// What the video says in a few lines, then its main points; selecting a point plays from there.
private struct TVInfoSummary: View {
    let video: Video
    let control: TVPlayerControl
    @Environment(TVModel.self) private var model
    /// One line for each chapter, written on the iPhone and brought here by iCloud sync.
    @State private var chapters: ChapterSummaries?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let digest = model.digests[video.id] {
                    Text(digest.summary).font(.callout).foregroundStyle(.secondary)
                    ForEach(Array(digest.points.enumerated()), id: \.offset) { _, point in
                        Button { control.seek(to: point.start) } label: {
                            HStack(alignment: .top, spacing: 24) {
                                Text(clock(point.start)).monospacedDigit().foregroundStyle(.secondary).frame(width: 100, alignment: .leading)
                                Text(point.text).multilineTextAlignment(.leading)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.card)
                    }
                    chapterLines
                } else if model.summarizing.contains(video.id) {
                    HStack(spacing: 16) { ProgressView(); Text("Writing the summary…").foregroundStyle(.secondary) }
                } else if model.activeProvider != nil {
                    Button("Summarize", systemImage: "sparkles") { model.summarizeInBackground(video) }
                } else {
                    Text(TVModel.SummaryFailure.noProvider.errorDescription ?? "").foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 60).padding(.vertical, 20)
        }
        .task(id: model.digests[video.id]?.made) {
            let folder = model.profileFolder, id = video.id
            chapters = await Task.detached { ChapterSummaryStore.load(in: folder)[id] }.value
        }
    }

    @ViewBuilder private var chapterLines: some View {
        if let chapters, !chapters.starts.isEmpty {
            Text("By chapter").font(.headline).padding(.top, 12)
            ForEach(Array(zip(chapters.starts, chapters.lines).enumerated()), id: \.offset) { _, entry in
                Button { control.seek(to: entry.0) } label: {
                    HStack(alignment: .top, spacing: 24) {
                        Text(clock(entry.0)).monospacedDigit().foregroundStyle(.secondary).frame(width: 100, alignment: .leading)
                        Text(entry.1).multilineTextAlignment(.leading)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.card)
            }
        }
    }
}

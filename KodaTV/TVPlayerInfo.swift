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
            panel("Comments", TVInfoComments(video: video).environment(model)),
            panel("Ask", TVAskView(video: video, control: control).environment(model)),
        ]
    }

    private static func panel(_ title: String, _ content: some View) -> UIViewController {
        // A glass card like the transcript sheet, tinted so the words stay readable over a bright picture.
        // Its height is bounded, so the scroll area inside it stays within the card.
        let card = content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .glassEffect(.regular.tint(.black.opacity(0.4)), in: .rect(cornerRadius: 44))
            .padding(.horizontal, 60).padding(.vertical, 24)
            .frame(maxWidth: .infinity, maxHeight: 440)
            .environment(\.colorScheme, .dark)
        let host = UIHostingController(rootView: card)
        host.title = title
        host.view.backgroundColor = .clear
        host.preferredContentSize = CGSize(width: 0, height: 440)
        return host
    }
}

/// The video's comments in the Info panel: its watch page is loaded for the comment token, then the same
/// list the video page shows.
private struct TVInfoComments: View {
    let video: Video
    @Environment(TVModel.self) private var model
    @State private var page: WatchPage?
    @State private var comments: TVCommentsModel?

    var body: some View {
        ScrollView {
            Group {
                if let comments {
                    TVCommentsSection(model: comments, count: page?.commentCount)
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
                }
            }
            // Room for the focused comment to grow, or the scroll area cuts its corners square.
            .padding(.horizontal, 40).padding(.vertical, 24)
        }
        .clipShape(.rect(cornerRadius: 44))
        .task {
            page = try? await model.music.watchPage(video.id)
            if let token = page?.commentsToken {
                comments = TVCommentsModel(token: token, sortToken: page?.commentsSortToken, videoId: video.id, app: model)
            }
        }
    }
}

/// What the video says in a few lines, then its main points; selecting a point plays from there.
private struct TVInfoSummary: View {
    let video: Video
    let control: TVPlayerControl
    @Environment(TVModel.self) private var model
    /// One line for each chapter, written on the iPhone and brought here by iCloud sync.
    @State private var chapters: ChapterSummaries?

    private static func sentences(of text: String) -> [String] {
        var result: [String] = []
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: .bySentences) { sub, _, _, _ in
            if let sentence = sub?.trimmingCharacters(in: .whitespacesAndNewlines), !sentence.isEmpty { result.append(sentence) }
        }
        return result.isEmpty ? [text] : result
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let digest = model.digests[video.id] {
                    // One focus stop per sentence: a stop taller than the panel can't scroll back up to its top.
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(Self.sentences(of: digest.summary).enumerated()), id: \.offset) { _, sentence in
                            Button {} label: {
                                Text(sentence).font(.tv(.callout)).foregroundStyle(.secondary)
                                    .multilineTextAlignment(.leading)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                        }
                    }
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
            Text("By chapter").font(.tv(.headline, bold: true)).padding(.top, 12)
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

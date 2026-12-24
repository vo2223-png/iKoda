import KodaCore
import SwiftUI

/// A video's page: play it, read what it says (summary, main points, transcript), and Up Next.
struct TVVideoPage: View {
    let video: Video
    @Environment(TVModel.self) private var model
    @State private var page: WatchPage?
    @State private var failure: String?
    @State private var comments: TVCommentsModel?
    @FocusState private var primaryFocused: Bool

    private var digest: VideoDigest? { model.digests[video.id] }
    private var isSummarizing: Bool { model.summarizing.contains(video.id) }

    /// The channel from the card it was opened from, the count and date from the page's own details.
    private var byline: String {
        let known = page?.video ?? video
        return [video.channel?.name ?? known.channel?.name, known.views ?? video.views, known.published ?? video.published]
            .compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: " · ")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 50) {
                // One full-width focus section over the picture and its buttons, so Up from anything below,
                // under the picture too, lands on a button.
                header
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .focusSection()
                summary
                if let comments, let token = page?.commentsToken {
                    TVCommentsSection(model: comments, count: page?.commentCount)
                        .id(token)
                }
                if let related = page?.related.videos, !related.isEmpty {
                    TVShelfRow(title: "Up Next", videos: related)
                }
            }
            .padding(.horizontal, 60).padding(.vertical, 30)
        }
        .defaultFocus($primaryFocused, true)
        .task { await model.loadSubscriptions() }
        .task {
            page = try? await model.music.watchPage(video.id)
            if let token = page?.commentsToken {
                comments = TVCommentsModel(token: token, sortToken: page?.commentsSortToken, videoId: video.id, app: model)
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 60) {
            TVThumbnail(video: video, fraction: model.fraction(of: video))
                .frame(width: 780)
            VStack(alignment: .leading, spacing: 16) {
                Text(video.title).font(.title2).fontWeight(.semibold).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                Text(byline).font(.callout).foregroundStyle(.secondary)
                if let text = page?.description, !text.isEmpty {
                    Text(text).font(.caption).foregroundStyle(.secondary).lineLimit(4)
                }
                HStack(spacing: 20) {
                    if let resume = model.resumePoint(of: video) {
                        Button { model.playRequest = TVPlayRequest(video: video, start: resume) } label: {
                            Label("Resume \(clock(resume))", systemImage: "play.fill").lineLimit(1).fixedSize()
                        }
                        .focused($primaryFocused)
                        Button { model.playRequest = TVPlayRequest(video: video) } label: {
                            Label("Restart", systemImage: "arrow.counterclockwise").lineLimit(1).fixedSize()
                        }
                    } else {
                        Button { model.playRequest = TVPlayRequest(video: video) } label: { Label("Play", systemImage: "play.fill") }
                            .focused($primaryFocused)
                    }
                    NavigationLink {
                        TVTranscriptView(video: video)
                    } label: {
                        Label("Transcript", systemImage: "text.alignleft").lineLimit(1).fixedSize()
                    }
                    NavigationLink {
                        TVAskView(video: video)
                    } label: {
                        Label("Ask", systemImage: "sparkles").lineLimit(1).fixedSize()
                    }
                }
                .padding(.top, 12)
                // A full-width focus section, so Up from any card below reaches these buttons.
                .frame(maxWidth: .infinity, alignment: .leading)
                .focusSection()
                // Its own row: the first one is full.
                let keptOut = model.isKeptOut(video)
                Button { model.setKeptOut(!keptOut, video) } label: {
                    Label(keptOut ? "Not in History" : "Keep Out of History", systemImage: keptOut ? "eye.slash.fill" : "eye.slash")
                        .lineLimit(1).fixedSize()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .focusSection()
            }
        }
    }

    @ViewBuilder private var summary: some View {
        VStack(alignment: .leading, spacing: 20) {
            if let digest, !digest.summary.isEmpty {
                HStack(spacing: 16) {
                    Text("Summary").font(.title3).fontWeight(.semibold)
                    Text(digest.topic)
                        .font(.caption).fontWeight(.medium)
                        .padding(.horizontal, 14).padding(.vertical, 5)
                        .background(.white.opacity(0.12), in: .capsule)
                }
                Text(digest.summary).font(.body).frame(maxWidth: 1400, alignment: .leading)
                if !digest.points.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(digest.points, id: \.self) { point in
                            Button { model.playRequest = TVPlayRequest(video: video, start: point.start) } label: {
                                HStack(alignment: .top, spacing: 24) {
                                    Text(clock(point.start)).monospacedDigit().foregroundStyle(.secondary).frame(width: 90, alignment: .leading)
                                    Text(point.text).multilineTextAlignment(.leading)
                                    Spacer(minLength: 0)
                                }
                                .frame(maxWidth: 1400)
                            }
                            .buttonStyle(.card)
                        }
                    }
                }
            }
            summaryAction
            if let failure { Text(failure).font(.caption).foregroundStyle(.secondary).frame(maxWidth: 1400, alignment: .leading) }
        }
    }

    @ViewBuilder private var summaryAction: some View {
        if model.activeProvider == nil {
            if digest == nil {
                Text(TVModel.SummaryFailure.noProvider.errorDescription ?? "")
                    .font(.caption).foregroundStyle(.secondary).frame(maxWidth: 1400, alignment: .leading)
            }
        } else {
            Button {
                Task { await summarize() }
            } label: {
                Label(isSummarizing ? "Writing the summary…" : digest == nil ? "Summarize" : "Write It Again", systemImage: "sparkles")
            }
            .disabled(isSummarizing)
        }
    }

    private func summarize() async {
        failure = nil
        do {
            try await model.summarize(video)
        } catch {
            failure = error.localizedDescription
        }
    }
}

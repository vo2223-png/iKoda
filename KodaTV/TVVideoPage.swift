import KodaCore
import SwiftUI

/// A video's page: play it, read what it says (summary, main points, transcript), and Up Next.
struct TVVideoPage: View {
    let video: Video
    @Environment(TVModel.self) private var model
    @State private var page: WatchPage?
    @State private var playing: TVPlayRequest?
    @State private var isSummarizing = false
    @State private var failure: String?

    private var digest: VideoDigest? { model.digests[video.id] }

    /// The channel from the card it was opened from, the count and date from the page's own details.
    private var byline: String {
        let known = page?.video ?? video
        return [video.channel?.name ?? known.channel?.name, known.views ?? video.views, known.published ?? video.published]
            .compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: " · ")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 50) {
                header
                summary
                if let related = page?.related.videos, !related.isEmpty {
                    TVShelfRow(title: "Up Next", videos: related)
                }
            }
            .padding(.horizontal, 60).padding(.vertical, 30)
        }
        .task { page = try? await model.music.watchPage(video.id) }
        .fullScreenCover(item: $playing) { TVPlayerScreen(request: $0) }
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
                        Button { playing = TVPlayRequest(video: video, start: resume) } label: {
                            Label("Resume \(clock(resume))", systemImage: "play.fill").lineLimit(1).fixedSize()
                        }
                        Button { playing = TVPlayRequest(video: video) } label: {
                            Label("Restart", systemImage: "arrow.counterclockwise").lineLimit(1).fixedSize()
                        }
                    } else {
                        Button { playing = TVPlayRequest(video: video) } label: { Label("Play", systemImage: "play.fill") }
                    }
                    NavigationLink {
                        TVTranscriptView(video: video)
                    } label: {
                        Label("Transcript", systemImage: "text.alignleft")
                    }
                }
                .padding(.top, 12)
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
                            Button { playing = TVPlayRequest(video: video, start: point.start) } label: {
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
        isSummarizing = true
        failure = nil
        defer { isSummarizing = false }
        do {
            try await model.summarize(video)
        } catch {
            failure = error.localizedDescription
        }
    }
}

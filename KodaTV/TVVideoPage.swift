import KodaCore
import SwiftUI

/// A screen opened from a video's page. It covers the page rather than being pushed on it: Back would
/// close the page with everything pushed there, and it can't be caught inside a cover.
enum TVPageScreen: Hashable, Identifiable {
    case transcript(Video), ask(Video), recap(Video, upTo: TimeInterval), save(Video), channel(ChannelRef, id: String), playlist(VideoPlaylistSummary)

    var id: Self { self }
}

struct TVPageScreenView: View {
    let screen: TVPageScreen

    var body: some View {
        NavigationStack {
            switch screen {
            case .transcript(let video): TVTranscriptView(video: video)
            case .ask(let video): TVAskView(video: video)
            case .recap(let video, let upTo): TVAskView(video: video, recapUpTo: upTo)
            case .save(let video): TVSaveView(video: video)
            case .channel(let channel, let id): TVChannelPage(channel: channel, id: id)
            case .playlist(let playlist): TVPlaylistPage(playlist: playlist, isOwn: false)
            }
        }
        .background(TVPageBackground())
    }
}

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

    /// Who it is from, with the picture and id the page knows where the card didn't.
    private var channel: ChannelRef? { page?.video.channel ?? video.channel }

    /// The video as it is saved to a playlist or hidden: the card's own, or the page's where a link opened it by id alone.
    private var known: Video {
        var known = video.title.isEmpty ? page?.video ?? video : video
        if known.channel == nil { known.channel = page?.video.channel }
        return known
    }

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
                account
                summary
                if let comments, let token = page?.commentsToken {
                    TVCommentsSection(model: comments, count: page?.commentCount)
                        .id(token)
                }
                let related = model.library.offerable(page?.related.videos ?? [])
                if !related.isEmpty { TVShelfRow(title: "Up Next", videos: related) }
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
                Text(video.title).font(.tv(.title2)).fontWeight(.semibold).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                Text(byline).font(.tv(.callout)).foregroundStyle(.secondary)
                if let text = page?.description, !text.isEmpty {
                    Text(text).font(.tv(.caption)).foregroundStyle(.secondary).lineLimit(4)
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
                    Button { model.pageScreen = .transcript(video) } label: {
                        Label("Transcript", systemImage: "text.alignleft").lineLimit(1).fixedSize()
                    }
                    Button { model.pageScreen = .ask(video) } label: {
                        Label("Ask", systemImage: "sparkles").lineLimit(1).fixedSize()
                    }
                }
                .padding(.top, 12)
                // A full-width focus section, so Up from any card below reaches these buttons.
                .frame(maxWidth: .infinity, alignment: .leading)
                .focusSection()
                // Its own row: the first one is full.
                let keptOut = model.isKeptOut(video)
                HStack(spacing: 20) {
                    // Worth offering once there is enough behind to have forgotten.
                    if let resume = model.resumePoint(of: video), resume >= 300, model.activeProvider != nil {
                        Button { model.pageScreen = .recap(video, upTo: resume) } label: {
                            Label("What Did I Miss?", systemImage: "arrow.counterclockwise.circle").lineLimit(1).fixedSize()
                        }
                    }
                    Button { model.setKeptOut(!keptOut, video) } label: {
                        Label(keptOut ? "Not in History" : "Keep Out of History", systemImage: keptOut ? "eye.slash.fill" : "eye.slash")
                            .lineLimit(1).fixedSize()
                    }
                    TVNotInterestedButton(video: known)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .focusSection()
            }
        }
    }

    /// The channel and what the account does with the video: Subscribe, Like, Save.
    @ViewBuilder private var account: some View {
        let canSave = model.hasAccount || !model.library.videoPlaylists.isEmpty
        if channel?.id != nil || canSave {
            HStack(spacing: 24) {
                if let channel, let id = channel.id {
                    TVChannelLink(channel: channel, id: id, subscribers: page?.subscribers)
                    TVSubscribeButton(channel: channel, pageSubscribed: page?.isSubscribed)
                }
                if let page { TVLikeButton(video: video, page: page) }
                if canSave {
                    Button { model.pageScreen = .save(known) } label: { Label("Save", systemImage: "bookmark").lineLimit(1).fixedSize() }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .focusSection()
        }
    }

    @ViewBuilder private var summary: some View {
        VStack(alignment: .leading, spacing: 20) {
            if let digest, !digest.summary.isEmpty {
                HStack(spacing: 16) {
                    Text("Summary").font(.tv(.title3)).fontWeight(.semibold)
                    Text(digest.topic)
                        .font(.tv(.caption)).fontWeight(.medium)
                        .padding(.horizontal, 14).padding(.vertical, 5)
                        .background(.white.opacity(0.12), in: .capsule)
                }
                Text(digest.summary).font(.tv(.body)).frame(maxWidth: 1400, alignment: .leading)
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
            if let failure { Text(failure).font(.tv(.caption)).foregroundStyle(.secondary).frame(maxWidth: 1400, alignment: .leading) }
        }
    }

    @ViewBuilder private var summaryAction: some View {
        if model.activeProvider == nil {
            if digest == nil {
                Text(TVModel.SummaryFailure.noProvider.errorDescription ?? "")
                    .font(.tv(.caption)).foregroundStyle(.secondary).frame(maxWidth: 1400, alignment: .leading)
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

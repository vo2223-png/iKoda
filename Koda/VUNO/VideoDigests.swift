import KodaCore
import SwiftUI

/// The short summaries and topics of the videos on a list, made from the transcripts Koda has
/// already read, one video at a time and only when asked for.
@MainActor
@Observable
final class VideoDigests {
    enum Status {
        case summary(VideoDigest)
        /// Read, with captions, not yet summarized.
        case available
        case noCaptions
        /// Not read yet: it has no transcript to summarize.
        case unread
    }

    struct Progress: Equatable {
        var done: Int
        var total: Int
    }

    private(set) var digests: [String: VideoDigest] = [:]
    private var counts: [String: Int] = [:]
    private(set) var progress: Progress?
    /// The video being read now.
    private(set) var working: String?
    private(set) var provider = AIProvider.apple
    var failure: String?
    private var directory: URL?
    private var run: Task<Void, Never>?

    var isRunning: Bool { progress != nil }

    /// What is kept in this profile, read again from disk (kept for good, even when the history is cleared).
    func load(_ directory: URL?) async {
        self.directory = directory
        guard let directory, !isRunning else { return }
        let (kept, passages) = await Task.detached(priority: .userInitiated) {
            (VideoDigestStore.load(in: directory), TranscriptIndex.passageCounts(in: directory))
        }.value
        guard !isRunning else { return }
        digests = kept
        counts = passages
    }

    func status(_ video: Video) -> Status {
        if let digest = digests[video.id] { return .summary(digest) }
        guard let count = counts[video.id] else { return .unread }
        return count == 0 ? .noCaptions : .available
    }

    /// The videos that can be summarized now.
    func ready(in videos: [Video]) -> [Video] {
        videos.filter { if case .available = status($0) { true } else { false } }
    }

    func summarize(_ videos: [Video], app: AppModel) {
        guard !isRunning, let directory, !videos.isEmpty else { return }
        let chosen = app.settings.aiProvider
        let model = app.settings.aiModel(for: chosen)
        provider = chosen
        let detail = app.settings.digestDetail
        let skipsSponsors = app.settings.skipsSponsors
        failure = nil
        progress = Progress(done: 0, total: videos.count)
        run = Task {
            defer { progress = nil; working = nil }
            do {
                let reader = try app.ai.reader(for: chosen, model: model)
                for video in videos {
                    try Task.checkCancellation()
                    working = video.id
                    let passages = await Task.detached(priority: .userInitiated) {
                        TranscriptIndex.passages(of: video.id, in: directory)
                    }.value ?? []
                    do {
                        // The parts SponsorBlock marks as sponsors are not read, when skipping them is on.
                        let skipped = skipsSponsors ? await Self.sponsorTimes(of: video.id) : []
                        if !passages.isEmpty, let digest = try await VideoDigester.digest(of: video, passages: passages, reader: reader,
                                                                                         detail: detail, skipping: skipped) {
                            digests[video.id] = digest
                            let kept = digests
                            await Task.detached { VideoDigestStore.save(kept, in: directory) }.value
                        }
                    } catch AIError.refused, AIError.tooLarge, AIError.badReply {
                        // This one video can't be read; the rest can.
                    }
                    progress?.done += 1
                }
            } catch is CancellationError {
            } catch {
                failure = error.localizedDescription
            }
        }
    }

    func stop() { run?.cancel() }

    /// The videos on a list that have a summary to write again, in the detail now chosen.
    func rewritable(in videos: [Video]) -> [Video] {
        videos.filter { if case .summary(let digest) = status($0), !digest.summary.isEmpty { true } else { false } }
    }

    private static func sponsorTimes(of videoId: String) async -> [ClosedRange<TimeInterval>] {
        let skipped: Set<SponsorSegment.Category> = [.sponsor, .selfpromo, .interaction]
        return await SponsorBlock.segments(for: videoId)
            .filter { skipped.contains($0.category) && $0.end >= $0.start }
            .map { $0.start...$0.end }
    }
}

/// Under a video's row: its summary, or what can be done about not having one.
struct DigestLine: View {
    let video: Video
    let onSummarize: () -> Void
    @Environment(AppModel.self) private var app

    var body: some View {
        let digests = app.digests
        Group {
            if digests.working == video.id {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Summarizing…")
                }
                .foregroundStyle(.secondary)
            } else {
                switch digests.status(video) {
                case .summary(let digest) where digest.summary.isEmpty:
                    // A song, or a video with next to no speech: filed, with nothing to say about it.
                    Label(digest.topic, systemImage: "tag").foregroundStyle(.tertiary)
                case .summary(let digest):
                    Text(digest.summary).foregroundStyle(.secondary).lineLimit(4)
                case .available:
                    Button("Summarize", systemImage: "sparkles", action: onSummarize)
                        .buttonStyle(.glass)
                        .controlSize(.small)
                case .noCaptions:
                    Label("No captions to summarize", systemImage: "captions.bubble").foregroundStyle(.tertiary)
                case .unread:
                    if app.transcriptCrawler.isOn {
                        Label("Waiting for captions", systemImage: "clock").foregroundStyle(.tertiary)
                    }
                }
            }
        }
        .font(.scaled(.footnote))
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.smooth, value: digests.digests[video.id])
    }
}

/// A video's summary where one is only to be read (History, search results): nothing when it has none.
struct DigestText: View {
    let video: Video
    @Environment(AppModel.self) private var app

    var body: some View {
        if case .summary(let digest) = app.digests.status(video), !digest.summary.isEmpty {
            Text(digest.summary)
                .font(.scaled(.footnote))
                .foregroundStyle(.secondary)
                .lineLimit(4)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Where a run of summaries stands: the count, a way to stop, and who is reading the transcripts.
struct DigestProgressBar: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let digests = app.digests
        if let progress = digests.progress {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Summarizing \(min(progress.done + 1, progress.total)) of \(progress.total)…")
                        .font(.scaled(.subheadline).weight(.semibold))
                        .contentTransition(.numericText())
                    Spacer()
                    Button("Stop") { digests.stop() }.buttonStyle(.plain).foregroundStyle(.tint)
                }
                ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
                Label(digests.provider.isCloud ? "Sent to \(digests.provider.title)" : "\(digests.provider.title) · Stays on this device",
                      systemImage: digests.provider.isCloud ? "icloud" : "lock")
                    .font(.scaled(.caption))
                    .foregroundStyle(.secondary)
            }
            .padding(14)
            .glassEffect(.regular, in: .rect(cornerRadius: 18, style: .continuous))
            .padding(.horizontal, VideoMetrics.side)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        } else if let failure = digests.failure {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(failure).font(.scaled(.footnote)).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button("Dismiss") { digests.failure = nil }.buttonStyle(.plain).foregroundStyle(.tint)
            }
            .padding(14)
            .glassEffect(.regular, in: .rect(cornerRadius: 18, style: .continuous))
            .padding(.horizontal, VideoMetrics.side)
        }
    }
}

import KodaCore
import SwiftUI

/// The line about each chapter of the videos whose chapters were summarized, made from the
/// transcript on request, one video at a time.
@MainActor
@Observable
final class ChapterDigests {
    private(set) var kept: [String: ChapterSummaries] = [:]
    /// The video being summarized and how far it is.
    private(set) var working: String?
    private(set) var done = 0
    private(set) var total = 0
    private(set) var provider = AIProvider.apple
    var failure: String?
    private var directory: URL?
    private var run: Task<Void, Never>?

    var isRunning: Bool { working != nil }

    /// What is kept in this profile, read again from disk (kept for good, even when the history is cleared).
    func load(_ directory: URL?) async {
        self.directory = directory
        guard let directory, !isRunning else { return }
        let stored = await Task.detached(priority: .userInitiated) { ChapterSummaryStore.load(in: directory) }.value
        guard !isRunning else { return }
        kept = stored
    }

    /// The lines of `video`'s chapters, when they were made for these chapters.
    func summaries(for video: Video, chapters: [VideoChapter]) -> ChapterSummaries? {
        kept[video.id].flatMap { $0.matches(chapters) ? $0 : nil }
    }

    /// `tracks` are the captions of the video if it is the one playing, for when its transcript
    /// hasn't been read yet.
    func summarize(_ video: Video, chapters: [VideoChapter], tracks: [CaptionTrack], app: AppModel) {
        guard !isRunning, let directory, !chapters.isEmpty else { return }
        let chosen = app.settings.aiProvider
        let model = app.settings.aiModel(for: chosen)
        provider = chosen
        failure = nil
        done = 0
        total = chapters.count
        working = video.id
        run = Task {
            defer { working = nil }
            do {
                let reader = try app.ai.reader(for: chosen, model: model)
                var passages = await Task.detached(priority: .userInitiated) {
                    TranscriptIndex.passages(of: video.id, in: directory)
                }.value ?? []
                if passages.isEmpty, !tracks.isEmpty {
                    let transcript = TranscriptModel(videoId: video.id, tracks: tracks) { [app, video] in app.indexTranscript($0, of: video) }
                    await transcript.load(music: app.music)
                    if let loaded = transcript.state.value { passages = IndexedTranscript(video: video, transcript: loaded).passages }
                }
                guard !passages.isEmpty else {
                    failure = "This video has no captions to summarize."
                    return
                }
                let made = try await ChapterSummarizer.summarize(chapters, of: video, passages: passages, reader: reader) { count in
                    Task { @MainActor in self.done = count }
                }
                kept[video.id] = made
                let all = kept
                await Task.detached { ChapterSummaryStore.save(all, in: directory) }.value
            } catch is CancellationError {
            } catch {
                failure = error.localizedDescription
            }
        }
    }

    func stop() { run?.cancel() }
}

/// Asks to summarize a video's chapters, naming who reads the transcript; while it runs, shows
/// how far it is. Nothing once the chapters have their lines.
struct ChapterSummarizeButton: View {
    let video: Video
    let chapters: [VideoChapter]
    let tracks: [CaptionTrack]
    @Environment(AppModel.self) private var app
    @State private var confirming = false

    var body: some View {
        let digests = app.chapterDigests
        if digests.working == video.id {
            ProgressView().controlSize(.small)
        } else if digests.summaries(for: video, chapters: chapters) == nil, !digests.isRunning {
            let provider = app.settings.aiProvider
            Button("Summarize Chapters", systemImage: "sparkles") { confirming = true }
                .confirmationDialog("Summarize \(chapters.count) chapters?", isPresented: $confirming, titleVisibility: .visible) {
                    Button("Summarize") { digests.summarize(video, chapters: chapters, tracks: tracks, app: app) }
                } message: {
                    Text(provider.isCloud ? "The transcript is sent to \(provider.title), which may count against your plan."
                                          : "\(provider.title) reads the transcript on this device.")
                }
        }
    }
}

/// Where a run stands: the count, a way to stop and who is reading; or why it stopped.
struct ChapterSummaryProgress: View {
    let video: Video
    @Environment(AppModel.self) private var app

    var body: some View {
        let digests = app.chapterDigests
        if digests.working == video.id {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Summarizing \(min(digests.done + 1, digests.total)) of \(digests.total)…")
                        .font(.scaled(.subheadline).weight(.semibold))
                        .contentTransition(.numericText())
                    Spacer()
                    Button("Stop") { digests.stop() }.buttonStyle(.plain).foregroundStyle(.tint)
                }
                ProgressView(value: Double(digests.done), total: Double(max(digests.total, 1)))
                Label(digests.provider.isCloud ? "Sent to \(digests.provider.title)" : "\(digests.provider.title) · Stays on this device",
                      systemImage: digests.provider.isCloud ? "icloud" : "lock")
                    .font(.scaled(.caption))
                    .foregroundStyle(.secondary)
            }
            .padding(14)
            .glassEffect(.regular, in: .rect(cornerRadius: 18, style: .continuous))
            .transition(.move(edge: .bottom).combined(with: .opacity))
        } else if let failure = digests.failure {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(failure).font(.scaled(.footnote)).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button("Dismiss") { digests.failure = nil }.buttonStyle(.plain).foregroundStyle(.tint)
            }
            .padding(14)
            .glassEffect(.regular, in: .rect(cornerRadius: 18, style: .continuous))
        }
    }
}

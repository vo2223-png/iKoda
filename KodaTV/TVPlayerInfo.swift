import KodaCore
import SwiftUI
import UIKit

/// The tabs of the player's Info panel, which the remote opens with a swipe down: the summary and its
/// main points, the transcript following the video (with Skim), and Ask about the moment. Each is a
/// SwiftUI view on the player's own panel, so the video keeps playing behind it.
@MainActor
enum TVPlayerInfo {
    static func panels(video: Video, model: TVModel, control: TVPlayerControl) -> [UIViewController] {
        [
            panel("Summary", TVInfoSummary(video: video, control: control).environment(model)),
            panel("Transcript", TVInfoTranscript(video: video, control: control).environment(model)),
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

/// The transcript with the playing line marked, kept in view as the video plays; selecting a line plays
/// from there. Skim plays only the passages behind the summary's main points.
private struct TVInfoTranscript: View {
    let video: Video
    let control: TVPlayerControl
    @Environment(TVModel.self) private var model
    @State private var phase = Phase.loading
    @State private var sponsors: [ClosedRange<TimeInterval>] = []
    @FocusState private var focused: Int?
    /// The time of the moment just saved, so the button can say so.
    @State private var saved: TimeInterval?

    private enum Phase { case loading, ready(Transcript), noCaptions, failed(String) }

    var body: some View {
        switch phase {
        case .loading: TVStatus(message: nil).task { await load() }
        case .noCaptions: TVStatus(message: "This video has no captions to read.")
        case .failed(let message): TVStatus(message: message) { Task { await load() } }
        case .ready(let transcript): ready(transcript)
        }
    }

    private func ready(_ transcript: Transcript) -> some View {
        let current = transcript.paragraphIndex(at: control.time)
        return ScrollViewReader { proxy in
            VStack(alignment: .leading, spacing: 0) {
                skimBar(transcript, current: current)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(transcript.paragraphs) { paragraph in
                            row(paragraph, isCurrent: paragraph.id == current)
                        }
                    }
                    .padding(.horizontal, 60).padding(.vertical, 12)
                }
                .focusSection()
            }
            .onAppear {
                if let current { focused = current; proxy.scrollTo(current, anchor: .center) }
            }
            // Focus goes with the video only while it is on the line that was playing; once the viewer has
            // moved off it, to another line, the tabs or the buttons above, it stays where they put it.
            .onChange(of: current) { old, new in
                guard let new, let old else { return }
                if focused == old {
                    focused = new
                    withAnimation { proxy.scrollTo(new, anchor: .center) }
                }
            }
        }
        .task { if model.skipsSponsors { sponsors = await TVModel.sponsorTimes(of: video.id) } }
    }

    private func row(_ paragraph: TranscriptParagraph, isCurrent: Bool) -> some View {
        let skipped = control.plan.map { $0.step(at: paragraph.start) != .play } ?? false
        return Button { control.seek(to: paragraph.start) } label: {
            HStack(alignment: .top, spacing: 24) {
                Text(clock(paragraph.start)).monospacedDigit().foregroundStyle(isCurrent ? TVTheme.lace : .secondary).frame(width: 100, alignment: .leading)
                Text(paragraph.text)
                    .fontWeight(isCurrent ? .semibold : .regular)
                    .foregroundStyle(isCurrent ? TVTheme.lace : .primary)
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .opacity(skipped ? 0.45 : 1)
        }
        .buttonStyle(.card)
        .contextMenu {
            Button("Save Moment", systemImage: "bookmark") { keep(paragraph) }
            if control.isSkimming {
                Button("Stop Skim", systemImage: "bolt.slash") { control.stopSkim() }
            } else if let plan = skimPlan {
                Button("Skim · \(minutes(plan.total)) min", systemImage: "bolt") { control.startSkim(plan) }
            }
        }
        .focused($focused, equals: paragraph.id)
        .id(paragraph.id)
    }

    // MARK: Skim

    private var skimPlan: SkimPlan? {
        guard let points = model.digests[video.id]?.points, !points.isEmpty else { return nil }
        let length = control.duration > 0 ? control.duration : (video.duration ?? 0)
        guard length > 0 else { return nil }
        let plan = SkimPlan(points: points.map(\.start), duration: length, skipping: sponsors)
        return plan.isEmpty ? nil : plan
    }

    private func skimBar(_ transcript: Transcript, current: Int?) -> some View {
        HStack(spacing: 24) {
            saveButton(transcript, current: current)
            if control.isSkimming {
                Button("Stop Skim", systemImage: "bolt.slash") { control.stopSkim() }
                Text("Playing the passages behind the main points. Made by AI, so it can miss things.").font(.caption).foregroundStyle(.secondary)
            } else if let plan = skimPlan {
                let whole = control.duration > 0 ? control.duration : (video.duration ?? 0)
                Button("Skim · \(minutes(plan.total)) of \(minutes(whole)) min", systemImage: "bolt") { control.startSkim(plan) }
                Text("Plays only the passages behind the main points and skips sponsor parts.").font(.caption).foregroundStyle(.secondary)
            } else {
                Text(model.digests[video.id] == nil ? "Write a summary with main points on the Summary tab to skim." : "This summary has no main points to skim.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 60).padding(.top, 12)
        // Its own focus section, so Down from the tabs lands on these buttons and not on a line below them.
        .focusSection()
    }

    /// Keeps the line now playing, with its time, as a saved moment.
    private func saveButton(_ transcript: Transcript, current: Int?) -> some View {
        let paragraph = current.flatMap { transcript.paragraphs.indices.contains($0) ? transcript.paragraphs[$0] : nil }
        let done = paragraph.map { saved == $0.start } ?? false
        return Button(done ? "Saved" : "Save Moment", systemImage: done ? "checkmark" : "bookmark") {
            if let paragraph { keep(paragraph) }
        }
        .disabled(paragraph == nil || done)
    }

    private func keep(_ paragraph: TranscriptParagraph) {
        model.library.saveMoment(video, at: paragraph.start, quote: paragraph.text)
        model.touch()
        saved = paragraph.start
    }

    private func minutes(_ seconds: TimeInterval) -> Int { max(1, Int((seconds / 60).rounded())) }

    private func load() async {
        phase = .loading
        do {
            phase = try await model.transcript(of: video).map(Phase.ready) ?? .noCaptions
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }
}

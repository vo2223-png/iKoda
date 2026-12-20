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
                skimBar
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(transcript.paragraphs) { paragraph in
                            row(paragraph, isCurrent: paragraph.id == current)
                        }
                    }
                    .padding(.horizontal, 60).padding(.vertical, 12)
                }
            }
            .onAppear {
                if let current { focused = current; proxy.scrollTo(current, anchor: .center) }
            }
            // Focus goes with the video unless the viewer has moved off the line that was playing.
            .onChange(of: current) { old, new in
                guard let new else { return }
                if focused == nil || focused == old {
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

    private var skimBar: some View {
        HStack(spacing: 24) {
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

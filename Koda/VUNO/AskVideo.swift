import AVFoundation
import KodaCore
import SwiftUI
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Ask This Video (from VUNO): questions about the video answered from its transcript by Apple
/// Intelligence on the device (`TranscriptAssistant`), each answer with the moments it comes
/// from, which play the video there. Summarize gives an overview and the key moments, as a
/// summarizer does. Shares the watch page's `TranscriptModel`, so the transcript loads once.
@MainActor
@Observable
final class AskModel: Identifiable {
    let transcript: TranscriptModel
    var draft = ""
    private(set) var exchanges: [Exchange] = []
    private var work: Task<Void, Never>?

    struct Exchange: Identifiable {
        let id = UUID()
        let question: VideoQuestion
        var answer = VideoAnswer()
        /// Sections of a long video read so far, while it's read.
        var reading: (done: Int, total: Int)?
        var failure: String?
        var isDone = false
    }

    init(transcript: TranscriptModel) {
        self.transcript = transcript
    }

    var videoId: String { transcript.videoId }
    var isAnswering: Bool { exchanges.last.map { !$0.isDone } ?? false }

    func ask(_ question: VideoQuestion, music: YouTubeMusic) {
        guard !isAnswering else { return }
        if case .question(let text) = question, text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return }
        draft = ""
        exchanges.append(Exchange(question: question))
        let index = exchanges.count - 1
        work = Task {
            await transcript.loadIfNeeded(music: music)
            guard let loaded = transcript.state.value else {
                finish(index, failure: "This video's transcript couldn't be loaded.")
                return
            }
            do {
                for try await update in TranscriptAssistant.ask(question, transcript: loaded, language: SyncedLyrics.listenerLanguage) {
                    switch update {
                    case .reading(let done, let total): exchanges[index].reading = (done, total)
                    case .answer(let answer):
                        exchanges[index].reading = nil
                        exchanges[index].answer = answer
                    }
                }
                let empty = exchanges[index].answer.text.isEmpty && !Task.isCancelled
                finish(index, failure: empty ? "No answer came back. Try asking another way." : nil)
            } catch is CancellationError {
                finish(index, failure: nil)
            } catch {
                finish(index, failure: Self.message(for: error))
            }
        }
    }

    func stop() {
        work?.cancel()
    }

    private func finish(_ index: Int, failure: String?) {
        guard exchanges.indices.contains(index) else { return }
        exchanges[index].reading = nil
        exchanges[index].failure = failure
        exchanges[index].isDone = true
    }

    private static func message(for error: Error) -> String {
        #if canImport(FoundationModels)
        if let error = error as? LanguageModelErrorDescribing { return error.askDescription }
        #endif
        return error.localizedDescription
    }
}

#if canImport(FoundationModels)
private protocol LanguageModelErrorDescribing { var askDescription: String { get } }

extension LanguageModelSession.GenerationError: LanguageModelErrorDescribing {
    fileprivate var askDescription: String {
        switch self {
        case .guardrailViolation, .refusal: "Apple Intelligence won't answer this one. Try asking another way."
        case .unsupportedLanguageOrLocale: "Apple Intelligence doesn't read this video's language yet."
        case .exceededContextWindowSize: "This video is too long to read."
        case .assetsUnavailable: "Apple Intelligence isn't ready yet. Try again in a moment."
        default: "Something went wrong. Try again."
        }
    }
}
#endif

// MARK: - The view

/// The questions and answers, with suggestions before the first and a field at the bottom.
/// Used by the sheet (iPhone, narrow Mac windows) and the Mac's side column.
struct AskVideoView: View {
    let model: AskModel
    let video: Video
    let playback: VideoPlayback
    /// The sheet's margin; none in the Mac's column (its page already has one).
    var inset: CGFloat = 20
    /// Typing takes a docked sheet up: the keyboard would leave it a sliver.
    var onTyping: () -> Void = {}
    @Environment(AppModel.self) private var app
    @FocusState private var fieldFocused: Bool

    var body: some View {
        switch TranscriptAssistant.availability {
        case .available: conversation
        case .notEnabled:
            ContentUnavailableView("Apple Intelligence Is Off", systemImage: "apple.intelligence",
                                   description: Text("Turn on Apple Intelligence in Settings to ask about videos."))
        case .notReady:
            ContentUnavailableView("Apple Intelligence Isn't Ready", systemImage: "apple.intelligence",
                                   description: Text("It's still getting ready on this device. Try again soon."))
        case .unsupported:
            ContentUnavailableView("Not Available", systemImage: "apple.intelligence",
                                   description: Text("Asking about videos needs a device with Apple Intelligence."))
        }
    }

    private var conversation: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if model.exchanges.isEmpty {
                    suggestions
                } else {
                    ForEach(model.exchanges) { exchange in
                        ExchangeView(exchange: exchange, transcript: model.transcript.state.value, play: play)
                    }
                }
            }
            .padding(.horizontal, inset)
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .defaultScrollAnchor(.bottom, for: .sizeChanges)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaBar(edge: .bottom) { field }
        .onChange(of: fieldFocused) { _, focused in
            if focused { onTyping() }
        }
    }

    private var suggestions: some View {
        VStack(alignment: .leading, spacing: 18) {
            Image(systemName: "apple.intelligence")
                .font(.scaledSystem(size: 34))
                .symbolRenderingMode(.multicolor)
            VStack(alignment: .leading, spacing: 6) {
                Text("Ask About This Video").font(.scaled(.title2).bold())
                Text("Answers come from the video's transcript and point to the moments they're from. Apple Intelligence reads it on this device.")
                    .font(.scaled(.subheadline))
                    .foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 10) {
                suggestion("Summarize", systemImage: "text.line.magnify", .summary)
                suggestion("What's the main point?", systemImage: "lightbulb", .question("What's the main point of this video?"))
                suggestion("What should I remember?", systemImage: "bookmark", .question("What are the most useful things to remember from this video?"))
            }
        }
    }

    private func suggestion(_ title: String, systemImage: String, _ question: VideoQuestion) -> some View {
        Button {
            model.ask(question, music: app.music)
        } label: {
            Label(title, systemImage: systemImage)
                .font(.scaled(.subheadline).weight(.semibold))
                .padding(.horizontal, 14)
                .frame(height: 36)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
    }

    private var field: some View {
        @Bindable var model = model
        let empty = model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return HStack(spacing: 8) {
            TextField("Ask about this video", text: $model.draft)
                .textFieldStyle(.plain)
                .focused($fieldFocused)
                .submitLabel(.send)
                .onSubmit(send)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .glassEffect(.regular.interactive(), in: .capsule)
            if model.isAnswering {
                Button("Stop", systemImage: "stop.circle.fill") { model.stop() }
                    .labelStyle(.iconOnly)
                    .font(.scaledSystem(size: 32))
                    .buttonStyle(.plain)
            } else {
                Button("Ask", systemImage: "arrow.up.circle.fill", action: send)
                    .labelStyle(.iconOnly)
                    .font(.scaledSystem(size: 32))
                    .buttonStyle(.plain)
                    // A plain button with its own colour doesn't dim when disabled.
                    .foregroundStyle(empty ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.tint))
                    .disabled(empty)
            }
        }
        .padding(.horizontal, inset == 0 ? 0 : 14)
        .padding(.vertical, 10)
        .animation(.smooth, value: model.isAnswering)
    }

    private func send() {
        model.ask(.question(model.draft), music: app.music)
    }

    private func play(_ moment: VideoMoment) {
        if playback.current?.id == video.id, playback.player.currentItem != nil {
            playback.seek(to: moment.start)
            playback.resume()
        } else {
            playback.play(video, startingAt: moment.start)
        }
    }
}

/// One question and its answer: the words as they're written, then the moments to play.
private struct ExchangeView: View {
    let exchange: AskModel.Exchange
    let transcript: KodaCore.Transcript?
    let play: (VideoMoment) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.scaled(.headline))
                .frame(maxWidth: .infinity, alignment: .leading)
            if let reading = exchange.reading {
                Label {
                    Text(reading.total > 1 ? "Reading part \(min(reading.done + 1, reading.total)) of \(reading.total)" : "Reading")
                } icon: {
                    ProgressView().controlSize(.small)
                }
                .font(.scaled(.subheadline))
                .foregroundStyle(.secondary)
                .contentTransition(.numericText())
            } else if !exchange.isDone, exchange.answer.text.isEmpty {
                Label { Text("Reading") } icon: { ProgressView().controlSize(.small) }
                    .font(.scaled(.subheadline))
                    .foregroundStyle(.secondary)
            }
            if !exchange.answer.text.isEmpty {
                Text(Self.formatted(exchange.answer.text))
                    .font(.scaled(.body))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !exchange.answer.moments.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text(isSummary ? "Key Moments" : "From the Video")
                        .font(.scaled(.subheadline).weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.bottom, 4)
                    ForEach(exchange.answer.moments) { moment in
                        MomentRow(moment: moment, text: momentText(moment)) { play(moment) }
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
            }
            if let failure = exchange.failure {
                Text(failure)
                    .font(.scaled(.subheadline))
                    .foregroundStyle(.secondary)
            }
        }
        .animation(.smooth, value: exchange.answer.moments)
        .animation(.smooth, value: exchange.reading?.done)
    }

    private var isSummary: Bool { exchange.question == .summary }

    private var title: String {
        switch exchange.question {
        case .summary: "Summary"
        case .question(let text): text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    /// A summary's moment has its own title; an answer's shows the passage it rests on.
    private func momentText(_ moment: VideoMoment) -> String {
        if !moment.title.isEmpty { return moment.title }
        guard let transcript, transcript.paragraphs.indices.contains(moment.paragraph) else { return "" }
        return transcript.paragraphs[moment.paragraph].text
    }

    /// The model's inline Markdown (bold, italics), with its line breaks kept.
    private static func formatted(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }
}

/// A moment's time and what happens there; tapping plays the video from it.
private struct MomentRow: View {
    let moment: VideoMoment
    let text: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(Duration.seconds(moment.start).formatted(.time(pattern: moment.start >= 3600 ? .hourMinuteSecond : .minuteSecond)))
                    .font(.scaled(.subheadline).monospacedDigit().weight(.semibold))
                    .foregroundStyle(.tint)
                    .frame(minWidth: 44, alignment: .leading)
                Text(text)
                    .font(.scaled(.subheadline))
                    .foregroundStyle(.primary)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "play.fill")
                    .font(.scaled(.caption))
                    .foregroundStyle(.tertiary)
            }
            .padding(.vertical, 8)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Play from \(Duration.seconds(moment.start).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))): \(text)")
    }
}

// MARK: - The sheet

struct AskVideoSheet: View {
    let model: AskModel
    let video: Video
    let playback: VideoPlayback
    let docked: PresentationDetent?
    @Environment(\.dismiss) private var dismiss
    @State private var detent: PresentationDetent

    init(model: AskModel, video: Video, playback: VideoPlayback, docked: PresentationDetent?) {
        self.model = model
        self.video = video
        self.playback = playback
        self.docked = docked
        _detent = State(initialValue: docked ?? .medium)
    }

    var body: some View {
        if Platform.isMac { macBody } else { phoneBody }
    }

    private var macBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Ask").font(.scaled(.title3).bold())
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding([.top, .horizontal], 24)
            AskVideoView(model: model, video: video, playback: playback, inset: 24)
        }
        // Short enough for a small window: a taller sheet pushed the question field out of it.
        .frame(minWidth: 560, idealWidth: 620, minHeight: 420, idealHeight: 640)
    }

    private var phoneBody: some View {
        NavigationStack {
            AskVideoView(model: model, video: video, playback: playback) { detent = .large }
                .navigationTitle("Ask")
                .toolbarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done", systemImage: "checkmark") { dismiss() }
                    }
                }
        }
        .dockedUnderPlayer(docked, detent: $detent)
    }
}

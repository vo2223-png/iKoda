import AVFoundation
import KodaCore
import SwiftUI

/// Ask This Video (from VUNO): questions about the video answered from its transcript by the
/// provider the listener picked (Apple Intelligence on the device, or a cloud provider with their
/// own key; `TranscriptAssistant`), each answer with the moments it comes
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

    func ask(_ question: VideoQuestion, music: YouTubeMusic, reader makeReader: () throws -> any ReadingModel) {
        guard !isAnswering else { return }
        if case .question(let text) = question, text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return }
        draft = ""
        exchanges.append(Exchange(question: question))
        let index = exchanges.count - 1
        let reader: any ReadingModel
        do {
            reader = try makeReader()
        } catch {
            finish(index, failure: error.localizedDescription)
            return
        }
        work = Task {
            await transcript.loadIfNeeded(music: music)
            guard let loaded = transcript.state.value else {
                finish(index, failure: "This video's transcript couldn't be loaded.")
                return
            }
            do {
                for try await update in TranscriptAssistant.ask(question, transcript: loaded, language: SyncedLyrics.listenerLanguage, reader: reader) {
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
                finish(index, failure: error.localizedDescription)
            }
        }
    }

    /// Takes back the last exchange, a failed one the listener doesn't want to keep.
    func discardLast() {
        guard !isAnswering, !exchanges.isEmpty else { return }
        exchanges.removeLast()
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
}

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
        if app.settings.aiProvider == .apple {
            switch OnDeviceReader.availability {
            case .available: conversation
            case .notEnabled:
                unavailable("Apple Intelligence Is Off", "Turn on Apple Intelligence in Settings, or pick another provider below.")
            case .notReady:
                unavailable("Apple Intelligence Isn't Ready", "It's still getting ready on this device. Try again soon, or pick another provider below.")
            case .unsupported:
                unavailable("Apple Intelligence Isn't Available", "This device can't run it. Pick another provider below.")
            }
        } else {
            conversation
        }
    }

    /// Why the on-device model can't answer, with the provider menu still in reach.
    private func unavailable(_ title: String, _ message: String) -> some View {
        ContentUnavailableView(title, systemImage: "apple.intelligence", description: Text(message))
            .safeAreaBar(edge: .bottom) { providerMenu.padding(.horizontal, inset == 0 ? 0 : 14).padding(.vertical, 10) }
    }

    private var conversation: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if model.exchanges.isEmpty {
                    suggestions
                } else {
                    ForEach(model.exchanges) { exchange in
                        ExchangeView(exchange: exchange, transcript: model.transcript.state.value, play: play,
                                     isLast: exchange.id == model.exchanges.last?.id, retry: retry, dismiss: model.discardLast)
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
                Text("Answers come from the video's transcript and point to the moments they're from.")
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

    /// The first screen's suggestions stay in reach once a conversation has begun, so a summary
    /// or another stock question is one tap away after any answer.
    private var quickAsks: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                suggestion("Summarize", systemImage: "text.line.magnify", .summary)
                suggestion("Main point", systemImage: "lightbulb", .question("What's the main point of this video?"))
                suggestion("What to remember", systemImage: "bookmark", .question("What are the most useful things to remember from this video?"))
            }
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
        .transition(.opacity)
    }

    private func suggestion(_ title: String, systemImage: String, _ question: VideoQuestion) -> some View {
        Button {
            ask(question)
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
        return VStack(alignment: .leading, spacing: 6) {
            if !model.exchanges.isEmpty, !model.isAnswering { quickAsks }
            providerMenu
            HStack(spacing: 8) {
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
        }
        .padding(.horizontal, inset == 0 ? 0 : 14)
        .padding(.vertical, 10)
        .animation(.smooth, value: model.isAnswering)
    }

    /// Who reads the video and where the transcript goes, always in sight, and the way to change
    /// both: a glass pill that opens a menu of providers and, for a cloud one, its models.
    private var providerMenu: some View {
        @Bindable var settings = app.settings
        let provider = settings.aiProvider
        return Menu {
            Section("On This Device") {
                providerButton(.apple)
            }
            Section("Cloud") {
                ForEach(AIProvider.allCases.filter(\.isCloud)) { providerButton($0) }
            }
            if provider.isCloud, app.ai.hasKey(provider) {
                let models = app.ai.models[provider] ?? []
                let chosen = settings.aiModel(for: provider)
                Section("\(provider.title) Model") {
                    Picker("Model", selection: Binding(get: { chosen }, set: { settings.setAIModel($0, for: provider) })) {
                        if !chosen.isEmpty, !models.contains(chosen) { Text(chosen).tag(chosen) }
                        ForEach(models, id: \.self) { Text($0).tag($0) }
                    }
                    .pickerStyle(.menu)
                    if models.isEmpty {
                        Text(app.ai.loading.contains(provider) ? "Loading Models…" : "No Models Found")
                    }
                    Button("Reload Models", systemImage: "arrow.clockwise") {
                        Task { await app.ai.loadModels(provider, refresh: true) }
                    }
                }
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: provider.symbol)
                    .font(.scaledSystem(size: 15, weight: .semibold))
                    .symbolRenderingMode(provider.isCloud ? .hierarchical : .multicolor)
                    .frame(width: 30, height: 30)
                    .background(.quaternary, in: .circle)
                VStack(alignment: .leading, spacing: 1) {
                    Text(providerTitle(provider))
                        .font(.scaled(.footnote).weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(provider.isCloud ? "Transcript is sent to \(provider.title)" : "Stays on this device")
                        .font(.scaled(.caption2))
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.scaledSystem(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.leading, 5)
            .padding(.trailing, 12)
            .padding(.vertical, 5)
            .contentShape(.capsule)
        }
        .menuStyle(.button)
        .menuOrder(.fixed)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .glassEffect(.regular.interactive(), in: .capsule)
        .task(id: provider) { await app.ai.loadModels(provider) }
        .accessibilityLabel("Reads with \(providerTitle(provider))")
        .accessibilityHint("Choose the provider and model")
    }

    private func providerButton(_ choice: AIProvider) -> some View {
        let usable = !choice.isCloud || app.ai.hasKey(choice)
        return Button {
            app.settings.aiProvider = choice
        } label: {
            if app.settings.aiProvider == choice {
                Label(choice.title, systemImage: "checkmark")
            } else {
                Text(usable ? choice.title : "\(choice.title) (Add Key in Settings)")
            }
        }
        .disabled(!usable)
    }

    /// The provider, and for a cloud one the model it will use.
    private func providerTitle(_ provider: AIProvider) -> String {
        guard provider.isCloud else { return provider.title }
        let model = app.settings.aiModel(for: provider)
        return model.isEmpty ? "\(provider.title) · Choose a Model" : "\(provider.title) · \(model)"
    }

    private func ask(_ question: VideoQuestion) {
        let provider = app.settings.aiProvider
        let name = app.settings.aiModel(for: provider)
        model.ask(question, music: app.music) { try app.ai.reader(for: provider, model: name) }
    }

    /// Asks the failed question again, in place of the failed answer.
    private func retry(_ question: VideoQuestion) {
        model.discardLast()
        ask(question)
    }

    private func send() {
        ask(.question(model.draft))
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
    /// Offered for the last exchange once it has failed.
    let isLast: Bool
    @Environment(AppModel.self) private var app
    let retry: (VideoQuestion) -> Void
    let dismiss: () -> Void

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
            if !exchange.answer.moments.isEmpty, !isSummary || app.settings.showsKeyMoments {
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
                if isLast {
                    HStack(spacing: 10) {
                        Button("Try Again", systemImage: "arrow.clockwise") { retry(exchange.question) }
                        Button("Back", systemImage: "chevron.backward", action: dismiss)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                    Text("Or pick another provider or model below.")
                        .font(.scaled(.footnote))
                        .foregroundStyle(.tertiary)
                }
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

// MARK: - From a video's menu

/// Ask about a video from a thumbnail's menu, with the video never opened: its captions come from
/// the same `/player` answer playing it would ask (kept for the minutes after, so pressing play
/// costs nothing more).
@MainActor
@Observable
final class VideoAskRequest: Identifiable {
    enum Phase {
        case looking
        case ready(AskModel)
        case failed
    }

    let video: Video
    private(set) var phase = Phase.looking

    init(video: Video, music: YouTubeMusic) {
        self.video = video
        Task {
            do {
                let tracks = try await music.videoStream(video.id).captionTracks
                phase = .ready(AskModel(transcript: TranscriptModel(videoId: video.id, tracks: tracks)))
            } catch {
                phase = .failed
            }
        }
    }
}

/// The Ask sheet for a video that isn't open.
struct VideoAskSheet: View {
    let request: VideoAskRequest
    @Environment(AppModel.self) private var app

    var body: some View {
        switch request.phase {
        case .ready(let model):
            AskVideoSheet(model: model, video: request.video, playback: app.videos, docked: nil)
        case .looking:
            progress(NSLocalizedString("Looking for captions", comment: ""))
        case .failed:
            ContentUnavailableView("Couldn't Reach the Video", systemImage: "wifi.exclamationmark",
                                   description: Text("Check the connection and try again."))
                .frame(minWidth: Platform.isMac ? 560 : nil, minHeight: Platform.isMac ? 420 : nil)
        }
    }

    private func progress(_ title: String) -> some View {
        ProgressView(title)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .frame(minWidth: Platform.isMac ? 560 : nil, minHeight: Platform.isMac ? 420 : nil)
            .presentationDetents([.medium])
    }
}

/// Whether Ask has a reader to use: Apple Intelligence here, or a cloud provider with a key.
extension AppModel {
    var canAskVideos: Bool {
        OnDeviceReader.availability != .unsupported || AIProvider.allCases.contains { $0.isCloud && ai.hasKey($0) }
    }
}

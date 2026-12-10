import KodaCore
import SwiftUI

/// One question put to everything Koda has read of the listener's videos: the passages that best
/// answer it are found in the transcript index, and the chosen provider answers from them.
@MainActor
@Observable
final class LibraryAskRequest: Identifiable {
    enum State: Equatable {
        case idle, reading, done
        case failed(String)
    }

    /// The videos a question is limited to, when it is put to a list and not to everything.
    struct Scope: Equatable {
        var title: String
        var ids: Set<String>
    }

    let scope: Scope?

    let id = UUID()
    var draft: String
    private(set) var question = ""
    private(set) var answer = LibraryAnswer()
    private(set) var state = State.idle
    /// What the answer was drawn from.
    private(set) var passages = 0
    private(set) var videos = 0
    private var work: Task<Void, Never>?

    init(question: String, scope: Scope? = nil) {
        draft = question
        self.scope = scope
    }

    var isReading: Bool { state == .reading }

    func ask(_ app: AppModel) {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let directory = app.library.directory else { return }
        work?.cancel()
        question = text
        answer = LibraryAnswer()
        state = .reading
        let provider = app.settings.aiProvider
        let model = app.settings.aiModel(for: provider)
        let scope = scope
        work = Task {
            let excerpts = await Task.detached(priority: .userInitiated) { TranscriptIndex.excerpts(for: text, videoIds: scope?.ids, in: directory) }.value
            guard !Task.isCancelled else { return }
            passages = excerpts.count
            videos = Set(excerpts.map(\.video.id)).count
            guard !excerpts.isEmpty else {
                state = .failed(scope.map { "None of the videos in \($0.title) that Koda has read say anything about that." }
                                ?? "None of the videos Koda has read say anything about that. Search Inside Saved Videos, in Settings, reads more of them.")
                return
            }
            let (updates, sink) = AsyncStream.makeStream(of: LibraryAnswer.self)
            let listening = Task { for await partial in updates { answer = partial } }
            defer { sink.finish() }
            do {
                let reader = try app.ai.reader(for: provider, model: model)
                let final = try await LibraryAssistant.ask(text, excerpts: excerpts, reader: reader) { sink.yield($0) }
                sink.finish()
                await listening.value
                answer = final
                state = final.text.isEmpty ? .failed("No answer came back. Try asking another way.") : .done
            } catch is CancellationError {
            } catch {
                sink.finish()
                await listening.value
                state = .failed(error.localizedDescription)
            }
        }
    }

    func stop() {
        work?.cancel()
        if isReading { state = answer.text.isEmpty ? .idle : .done }
    }
}

struct LibraryAskSheet: View {
    let request: LibraryAskRequest
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @FocusState private var fieldFocused: Bool

    var body: some View {
        if Platform.isMac { macBody } else { phoneBody }
    }

    private var macBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Ask Your Videos").font(.scaled(.title3).bold())
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding([.top, .horizontal], 24)
            content
        }
        .frame(minWidth: 560, idealWidth: 620, minHeight: 420, idealHeight: 640)
    }

    private var phoneBody: some View {
        NavigationStack {
            content
                .navigationTitle("Ask Your Videos")
                .toolbarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done", systemImage: "checkmark") { dismiss() }
                    }
                }
        }
    }

    @ViewBuilder
    private var content: some View {
        if app.settings.aiProvider == .apple, let problem = Self.onDevice(OnDeviceReader.availability) {
            ContentUnavailableView(problem.title, systemImage: "apple.intelligence", description: Text(problem.message))
                .safeAreaBar(edge: .bottom) { providerMenu }
        } else {
            conversation
                .task {
                    if request.state == .idle { request.ask(app) }
                    if request.draft.isEmpty { fieldFocused = true }
                }
        }
    }

    private static func onDevice(_ availability: OnDeviceAvailability) -> (title: String, message: String)? {
        switch availability {
        case .available: nil
        case .notEnabled: ("Apple Intelligence Is Off", "Turn on Apple Intelligence in Settings, or pick another provider below.")
        case .notReady: ("Apple Intelligence Isn't Ready", "It's still getting ready on this device. Try again soon, or pick another provider below.")
        case .unsupported: ("Apple Intelligence Isn't Available", "This device can't run it. Pick another provider below.")
        }
    }

    private var conversation: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let scope = request.scope {
                    Label("\(scope.title) · \(scope.ids.count) \(scope.ids.count == 1 ? "video" : "videos")", systemImage: "line.3.horizontal.decrease.circle")
                        .font(.scaled(.subheadline))
                        .foregroundStyle(.secondary)
                }
                if request.question.isEmpty {
                    Text("Ask anything about these videos. Koda answers from the ones it has read.")
                        .font(.scaled(.subheadline))
                        .foregroundStyle(.secondary)
                } else {
                    Text(request.question).font(.scaled(.headline))
                }
                if request.isReading, request.answer.text.isEmpty {
                    Label {
                        Text(request.passages == 0 ? "Looking through your videos" : "Reading \(request.passages) passages from \(request.videos) videos")
                    } icon: {
                        ProgressView().controlSize(.small)
                    }
                    .font(.scaled(.subheadline))
                    .foregroundStyle(.secondary)
                }
                if !request.answer.text.isEmpty {
                    Text((try? AttributedString(markdown: request.answer.text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
                        ?? AttributedString(request.answer.text))
                        .font(.scaled(.body))
                        .textSelection(.enabled)
                }
                if !request.answer.moments.isEmpty { moments }
                if case .failed(let message) = request.state {
                    Text(message).font(.scaled(.subheadline)).foregroundStyle(.secondary)
                    Button("Try Again", systemImage: "arrow.clockwise") { request.ask(app) }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                }
                if request.state == .done, request.passages > 0 {
                    Text("From \(request.passages) passages in \(request.videos) \(request.videos == 1 ? "video" : "videos") you've watched.")
                        .font(.scaled(.footnote))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(.smooth, value: request.answer.moments)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaBar(edge: .bottom) { field }
    }

    private var moments: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("From Your Videos")
                .font(.scaled(.subheadline).weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(request.answer.moments) { moment in
                HStack(alignment: .top, spacing: 0) {
                Button {
                    app.play(moment.video, at: moment.start)
                    dismiss()
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(moment.video.title.isEmpty ? "Untitled Video" : moment.video.title)
                            .font(.scaled(.subheadline).weight(.semibold))
                            .lineLimit(1)
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(VideoScrubber.format(moment.start))
                                .font(.scaled(.caption).monospacedDigit().weight(.medium))
                                .foregroundStyle(.tint)
                            Text(moment.quote)
                                .font(.scaled(.footnote))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Play \(moment.video.title) from \(VideoScrubber.format(moment.start))")
                SaveMomentButton(video: moment.video, start: moment.start, quote: moment.quote)
                    .padding(.top, 4)
                    .padding(.trailing, 2)
                }
                .background(.fill.quinary, in: .rect(cornerRadius: 14, style: .continuous))
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private var providerMenu: some View {
        AIProviderMenu(style: .pill(sends: "Passages")).padding(.horizontal, 14).padding(.vertical, 10)
    }

    private var field: some View {
        @Bindable var request = request
        let empty = request.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack(alignment: .leading, spacing: 6) {
            AIProviderMenu(style: .pill(sends: "Passages"))
            HStack(spacing: 8) {
                TextField("Ask your videos", text: $request.draft)
                    .textFieldStyle(.plain)
                    .focused($fieldFocused)
                    .submitLabel(.send)
                    .onSubmit { request.ask(app) }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .glassEffect(.regular.interactive(), in: .capsule)
                if request.isReading {
                    Button("Stop", systemImage: "stop.circle.fill") { request.stop() }
                        .labelStyle(.iconOnly)
                        .font(.scaledSystem(size: 32))
                        .buttonStyle(.plain)
                } else {
                    Button("Ask", systemImage: "arrow.up.circle.fill") { request.ask(app) }
                        .labelStyle(.iconOnly)
                        .font(.scaledSystem(size: 32))
                        .buttonStyle(.plain)
                        .foregroundStyle(empty ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.tint))
                        .disabled(empty)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

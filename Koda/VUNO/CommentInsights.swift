import KodaCore
import SwiftUI

/// What the commenters under a video say, written on request by the provider chosen for Ask This
/// Video. Asked only by a tap: with a cloud provider the comments leave the device. What it wrote is
/// kept for good in the profile (`CommentInsightStore`), so the video shows it again next time.
@Observable
final class CommentInsightsModel {
    enum State: Equatable {
        case idle
        case reading(String)
        case done(String)
        case failed(String)
    }

    private(set) var state: State = .idle
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private let videoId: String
    @ObservationIgnored private let directory: URL?

    init(videoId: String, directory: URL?) {
        self.videoId = videoId
        self.directory = directory
    }

    /// What was written the last time this video was read, if anything and nothing is under way.
    func restore() async {
        guard case .idle = state, let directory else { return }
        let id = videoId
        let saved = await Task.detached(priority: .userInitiated) { CommentInsightStore.load(id, in: directory) }.value
        if case .idle = state, let saved { state = .done(saved) }
    }

    func read(_ comments: [VideoComment], reader makeReader: () throws -> any ReadingModel) {
        let reader: any ReadingModel
        do {
            reader = try makeReader()
        } catch {
            state = .failed(error.localizedDescription)
            return
        }
        work?.cancel()
        state = .reading("")
        work = Task {
            do {
                let text = try await CommentInsights.read(comments, language: SyncedLyrics.listenerLanguage, reader: reader) { partial in
                    Task { @MainActor [weak self] in
                        // A late partial must never replace the finished text.
                        if case .reading = self?.state, !partial.isEmpty { self?.state = .reading(partial) }
                    }
                }
                guard !Task.isCancelled else { return }
                state = text.flatMap { $0.isEmpty ? nil : $0 }.map { .done($0) } ?? .failed("No insights came back. Try again.")
                if case .done(let written) = state, let directory {
                    let id = videoId
                    await Task.detached { CommentInsightStore.save(written, for: id, in: directory) }.value
                }
            } catch is CancellationError {
                state = .idle
            } catch {
                state = .failed(error.localizedDescription)
            }
        }
    }

    func stop() {
        work?.cancel()
        if case .reading = state { state = .idle }
    }
}

/// The top of the comments: a pill to ask and a button to pick who reads, then what the model
/// wrote as one compact card per section (Recurring Ideas, Thoughtful Objections, …).
struct CommentInsightsCard: View {
    let model: CommentInsightsModel
    let comments: [VideoComment]
    @Environment(AppModel.self) private var app
    @State private var confirming = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch model.state {
            case .idle:
                controls
            case .reading(let text), .done(let text):
                controls
                ForEach(Array(CommentInsights.sections(text).enumerated()), id: \.offset) { _, section in
                    sectionCard(section)
                }
            case .failed(let message):
                controls
                Text(message)
                    .font(.scaled(.footnote))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
            }
        }
        .animation(.smooth, value: model.state)
        .task { await model.restore() }
        .onDisappear { model.stop() }
    }

    /// The pill that reads the comments, the provider button, and where the comments go.
    private var controls: some View {
        let provider = app.settings.aiProvider
        return HStack(spacing: 8) {
            Button(action: ask) {
                HStack(spacing: 6) {
                    if case .reading = model.state {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: isDone ? "arrow.clockwise" : "sparkles")
                            .symbolRenderingMode(.hierarchical)
                    }
                    Text("Comment Insights")
                }
                .font(.scaled(.subheadline).weight(.semibold))
                .padding(.horizontal, 14)
                .frame(height: 36)
                .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.tint(.accentColor.opacity(0.25)).interactive(), in: .capsule)
            .disabled(comments.isEmpty || isReading)
            // A stray tap while scrolling must not be enough to send the comments off the device.
            .confirmationDialog("Send Comments to \(provider.title)?", isPresented: $confirming, titleVisibility: .visible) {
                Button("Send", action: send)
            } message: {
                Text("The comments under this video leave your device.")
            }
            AIProviderMenu(style: .icon)
                .disabled(isReading)
            Text(provider.isCloud ? "Sent to \(provider.title)" : "On this device")
                .font(.scaled(.caption2))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 0)
        }
    }

    private var isReading: Bool {
        if case .reading = model.state { true } else { false }
    }

    private var isDone: Bool {
        if case .done = model.state { true } else { false }
    }

    private func sectionCard(_ section: CommentInsights.Section) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            if !section.title.isEmpty {
                Label {
                    Text(section.title).font(.scaled(.footnote).weight(.semibold))
                } icon: {
                    Image(systemName: Self.symbol(for: section.title))
                        .foregroundStyle(Self.tint(for: section.title))
                }
            }
            ForEach(Array(section.points.enumerated()), id: \.offset) { _, point in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("•").foregroundStyle(.tertiary)
                    Text(point)
                }
                .font(.scaled(.footnote))
                .foregroundStyle(.primary.opacity(0.9))
                .textSelection(.enabled)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.fill.quinary, in: .rect(cornerRadius: 14, style: .continuous))
    }

    private static func symbol(for title: String) -> String {
        switch title {
        case "Recurring Ideas": "text.bubble"
        case "Thoughtful Objections": "bubble.left.and.bubble.right"
        case "Alternative Perspectives": "arrow.left.arrow.right"
        case "Open Questions": "questionmark.bubble"
        default: "bubble"
        }
    }

    private static func tint(for title: String) -> Color {
        switch title {
        case "Recurring Ideas": .blue
        case "Thoughtful Objections": .orange
        case "Alternative Perspectives": .purple
        case "Open Questions": .green
        default: .secondary
        }
    }

    private func ask() {
        if app.settings.aiProvider.isCloud { confirming = true } else { send() }
    }

    private func send() {
        let provider = app.settings.aiProvider
        let name = app.settings.aiModel(for: provider)
        model.read(comments) { try app.ai.reader(for: provider, model: name) }
    }
}

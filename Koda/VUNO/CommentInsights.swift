import KodaCore
import SwiftUI

/// What the commenters under a video say, written on request by the provider chosen for Ask This
/// Video. Asked only by a tap: with a cloud provider the comments leave the device.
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

/// The card at the top of the comments: a button to ask, then the few lines the model wrote.
struct CommentInsightsCard: View {
    let model: CommentInsightsModel
    let comments: [VideoComment]
    @Environment(AppModel.self) private var app

    var body: some View {
        let provider = app.settings.aiProvider
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Label("Comment Insights", systemImage: "sparkles")
                    .font(.scaled(.subheadline).weight(.semibold))
                Spacer(minLength: 0)
                switch model.state {
                case .idle, .failed:
                    EmptyView()
                case .reading:
                    ProgressView().controlSize(.small)
                case .done:
                    Button("Read Again", systemImage: "arrow.clockwise") { ask() }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                }
            }
            switch model.state {
            case .idle:
                Button("Summarize Comments", action: ask)
                    .buttonStyle(.glass)
                    .disabled(comments.isEmpty)
                Text(provider.isCloud ? "Comments are sent to \(provider.title)." : "Read on this device.")
                    .font(.scaled(.caption2))
                    .foregroundStyle(.secondary)
            case .reading(let text), .done(let text):
                if !text.isEmpty {
                    Text(text)
                        .font(.scaled(.subheadline))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
            case .failed(let message):
                Text(message).font(.scaled(.footnote)).foregroundStyle(.secondary)
                Button("Try Again", action: ask).buttonStyle(.glass)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.fill.quinary, in: .rect(cornerRadius: 16, style: .continuous))
        .animation(.smooth, value: model.state)
        .onDisappear { model.stop() }
    }

    private func ask() {
        let provider = app.settings.aiProvider
        let name = app.settings.aiModel(for: provider)
        model.read(comments) { try app.ai.reader(for: provider, model: name) }
    }
}

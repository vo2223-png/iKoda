import KodaCore
import SwiftUI

/// Ask a video a question and read the answer, as the iPhone does. The question is typed or, with the
/// Siri Remote, dictated: the microphone on the tvOS keyboard fills the field. The answer comes from the
/// video's own transcript, written by the paired AI provider, with the moments it rests on to play from.
///
/// In the player's Info panel it is given the player's control: it then asks about the moment the video is
/// paused at, from the transcript just before it, and a moment in the answer plays from there.
struct TVAskView: View {
    let video: Video
    var control: TVPlayerControl?
    @Environment(TVModel.self) private var model
    @State private var question = ""
    @State private var exchanges: [Exchange] = []
    @State private var asking: Task<Void, Never>?

    private struct Exchange: Identifiable {
        let id = UUID()
        var question: String
        var answer = VideoAnswer()
        var reading: (done: Int, total: Int)?
        var failure: String?
        var isWorking = true
    }

    private var canAsk: Bool { model.activeProvider != nil }

    var body: some View {
        List {
            Section {
                if canAsk {
                    TextField(control == nil ? "Ask about this video" : "Ask about this moment", text: $question)
                        .onSubmit(ask)
                    if control != nil {
                        Text("Uses the transcript just before where the video is when you ask. Sent to your AI provider.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    Text("Asking needs an AI provider. Pair with your iPhone in Settings to bring yours.")
                        .foregroundStyle(.secondary)
                }
            }
            ForEach(exchanges) { exchange in
                Section {
                    Text(exchange.answer.text.isEmpty && exchange.isWorking ? working(exchange) : exchange.answer.text)
                        .foregroundStyle(exchange.answer.text.isEmpty ? .secondary : .primary)
                    if let failure = exchange.failure { Text(failure).foregroundStyle(.secondary) }
                    ForEach(exchange.answer.moments) { moment in
                        Button {
                            if let control { control.seek(to: moment.start) } else { model.playRequest = TVPlayRequest(video: video, start: moment.start) }
                        } label: {
                            HStack(alignment: .top, spacing: 30) {
                                Text(clock(moment.start)).monospacedDigit().foregroundStyle(.secondary).frame(width: 100, alignment: .leading)
                                Text(moment.title).multilineTextAlignment(.leading)
                            }
                        }
                    }
                } header: {
                    Text(exchange.question)
                }
            }
        }
        .navigationTitle("Ask")
        .onDisappear { asking?.cancel() }
    }

    private func working(_ exchange: Exchange) -> String {
        guard let reading = exchange.reading else { return "Reading the video…" }
        return "Reading the video, part \(min(reading.done + 1, reading.total)) of \(reading.total)…"
    }

    private func ask() {
        let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
        // One question at a time: the next waits for the answer being written.
        guard !text.isEmpty, !exchanges.contains(where: \.isWorking) else { return }
        question = ""
        // Asked from the player: the video stops, and the answer comes from the lines around it.
        let around = control?.time
        control?.pause()
        exchanges.insert(Exchange(question: text), at: 0)
        let id = exchanges[0].id
        asking = Task {
            func update(_ change: (inout Exchange) -> Void) {
                if let index = exchanges.firstIndex(where: { $0.id == id }) { change(&exchanges[index]) }
            }
            defer { update { $0.isWorking = false } }
            do {
                let reader = try model.makeReader()
                guard let transcript = try await model.transcript(of: video) else {
                    update { $0.failure = "This video has no captions to read." }
                    return
                }
                var reading = transcript
                if let around {
                    let near = transcript.clipped(around: around)
                    if !near.paragraphs.isEmpty { reading = near }
                }
                for try await step in TranscriptAssistant.ask(.question(text), transcript: reading, language: Locale.current.language, reader: reader) {
                    switch step {
                    case .reading(let done, let total): update { $0.reading = (done, total) }
                    case .answer(let answer): update { $0.reading = nil; $0.answer = answer }
                    }
                }
                update { if $0.answer.text.isEmpty { $0.failure = "No answer came back. Try asking another way." } }
            } catch is CancellationError {
            } catch {
                update { $0.failure = error.localizedDescription }
            }
        }
    }
}

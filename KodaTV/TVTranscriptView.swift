import KodaCore
import SwiftUI

/// What a video says, a paragraph to a row with its time. Selecting a row plays from there; a
/// long press saves it as a moment; the search field narrows the rows to the ones that match.
struct TVTranscriptView: View {
    let video: Video
    @Environment(TVModel.self) private var model
    @State private var phase = Phase.loading
    @State private var query = ""
    @State private var playing: TVPlayRequest?

    private enum Phase {
        case loading, ready(Transcript), noCaptions, failed(String)
    }

    var body: some View {
        Group {
            switch phase {
            case .loading: TVStatus(message: nil)
            case .noCaptions: TVStatus(message: "This video has no captions to read.")
            case .failed(let message): TVStatus(message: message) { Task { await load() } }
            case .ready(let transcript): rows(of: transcript)
            }
        }
        .navigationTitle(video.title)
        .searchable(text: $query, prompt: "Search this transcript")
        .task { await load() }
        .fullScreenCover(item: $playing) { TVPlayerScreen(request: $0) }
    }

    private func rows(of transcript: Transcript) -> some View {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let paragraphs = needle.isEmpty ? transcript.paragraphs : transcript.paragraphs.filter { $0.text.localizedStandardContains(needle) }
        return List {
            if paragraphs.isEmpty {
                Text("Nothing in this transcript matches “\(needle)”.").foregroundStyle(.secondary)
            }
            ForEach(paragraphs) { paragraph in
                Button { playing = TVPlayRequest(video: video, start: paragraph.start) } label: {
                    HStack(alignment: .top, spacing: 30) {
                        Text(clock(paragraph.start)).monospacedDigit().foregroundStyle(.secondary).frame(width: 100, alignment: .leading)
                        Text(paragraph.text).multilineTextAlignment(.leading)
                    }
                }
                .contextMenu {
                    Button("Save Moment", systemImage: "bookmark") {
                        model.library.saveMoment(video, at: paragraph.start, quote: paragraph.text)
                        model.touch()
                    }
                }
            }
        }
    }

    private func load() async {
        phase = .loading
        do {
            if let transcript = try await model.transcript(of: video) {
                phase = .ready(transcript)
            } else {
                phase = .noCaptions
            }
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }
}

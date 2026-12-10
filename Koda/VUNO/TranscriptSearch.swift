import KodaCore
import SwiftUI

extension AppModel {
    /// Keeps the words of a transcript the listener opened, for finding the video again by what
    /// was said. Written off the main thread; the profile's folder holds it.
    func indexTranscript(_ transcript: Transcript, of video: Video) {
        guard let directory = library.directory else { return }
        let indexed = IndexedTranscript(
            video: video,
            passages: transcript.paragraphs.map { .init(start: $0.start, text: $0.text) })
        Task.detached(priority: .utility) { TranscriptIndex.save(indexed, in: directory) }
    }

    func transcriptHits(for query: String) async -> [TranscriptIndex.Hit] {
        guard let directory = library.directory else { return [] }
        return await Task.detached(priority: .userInitiated) { TranscriptIndex.search(query, in: directory) }.value
    }
}

/// Above a video search's results: the videos already watched (with their transcript opened)
/// whose words hold the search, each with the moments, which play from there.
struct TranscriptHitsSection: View {
    let query: String?
    @Environment(AppModel.self) private var app
    @State private var hits: [TranscriptIndex.Hit] = []

    var body: some View {
        Group {
            if !hits.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Label("In Videos You've Opened", systemImage: "text.magnifyingglass")
                        .font(.scaled(.headline))
                    ForEach(hits) { hit in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(hit.video.title)
                                .font(.scaled(.subheadline).weight(.semibold))
                                .lineLimit(1)
                            ForEach(hit.passages, id: \.self) { passage in
                                Button {
                                    app.videos.play(hit.video, startingAt: passage.start)
                                    app.open(.video(hit.video))
                                } label: {
                                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                                        Text(VideoScrubber.format(passage.start))
                                            .font(.scaled(.caption).monospacedDigit().weight(.medium))
                                            .foregroundStyle(.tint)
                                        Text(Self.snippet(passage.text, for: query ?? ""))
                                            .font(.scaled(.footnote))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                    }
                                    .contentShape(.rect)
                                }
                                .buttonStyle(.plain)
                            }
                            if hit.count > hit.passages.count {
                                Text("\(hit.count - hit.passages.count) more in this video")
                                    .font(.scaled(.caption2))
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.fill.quinary, in: .rect(cornerRadius: 14, style: .continuous))
                    }
                }
                .padding(.horizontal, VideoMetrics.side)
            }
        }
        .task(id: query) {
            guard let query, !query.isEmpty else { return hits = [] }
            hits = await app.transcriptHits(for: query)
        }
    }

    /// The words around the first match, with every searched word in bold.
    private static func snippet(_ text: String, for query: String) -> AttributedString {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        var shown = Substring(text)
        if text.count > 140, let first = words.compactMap({ text.range(of: $0, options: options) }).min(by: { $0.lowerBound < $1.lowerBound }) {
            let start = text.index(first.lowerBound, offsetBy: -40, limitedBy: text.startIndex) ?? text.startIndex
            shown = text[start...]
            if start != text.startIndex { shown = "…" + shown }
        }
        var result = AttributedString(shown)
        for word in words {
            var from = result.startIndex
            while from < result.endIndex, let range = result[from...].range(of: word, options: options) {
                result[range].inlinePresentationIntent = .stronglyEmphasized
                from = range.upperBound
            }
        }
        return result
    }
}

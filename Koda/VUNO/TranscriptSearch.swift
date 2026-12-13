import KodaCore
import SwiftUI

extension AppModel {
    /// Keeps the words of a transcript the listener opened, for finding the video again by what
    /// was said. Written off the main thread; the profile's folder holds it.
    func indexTranscript(_ transcript: Transcript, of video: Video) {
        guard let directory = library.directory else { return }
        let indexed = IndexedTranscript(video: video, transcript: transcript)
        Task.detached(priority: .utility) { TranscriptIndex.save(indexed, in: directory) }
    }

    /// Copy Transcript from a thumbnail's menu: reads the video's captions (the listener's language
    /// when it has them) and puts the whole text on the clipboard.
    func copyTranscript(of video: Video) async {
        do {
            let tracks = try await music.videoStream(video.id).captionTracks
            guard let track = CaptionTrack.preferred(in: tracks, languages: Locale.preferredLanguages) else {
                copyError = "This video has no captions."
                return
            }
            let transcript = try await music.transcript(track)
            indexTranscript(transcript, of: video)
            PlatformImages.copy(transcript.plainText)
            transcriptCopies += 1
        } catch {
            copyError = error.friendlyMessage
        }
    }

    /// Opens a video at a moment, as a search result or an answer's citation does.
    func play(_ video: Video, at start: TimeInterval) {
        videos.play(video, startingAt: start)
        open(.video(video))
    }

    func transcriptHits(for query: String) async -> [TranscriptIndex.Hit] {
        guard let directory = library.directory else { return [] }
        return await Task.detached(priority: .userInitiated) { TranscriptIndex.search(query, in: directory) }.value
    }
}

/// Above a video search's results: the videos already watched (with their transcript opened)
/// whose words hold the search, each with the moments, which play from there.
struct TranscriptHitsSection: View {
    let hits: [TranscriptIndex.Hit]
    let query: String?
    @Environment(AppModel.self) private var app

    /// With matches, or a search long enough to be a question, which can still be asked.
    static func shows(_ hits: [TranscriptIndex.Hit], for query: String?) -> Bool {
        !hits.isEmpty || (query?.split(whereSeparator: \.isWhitespace).count ?? 0) >= 3
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label(hits.isEmpty ? "Your Videos" : "In Your Videos", systemImage: "text.magnifyingglass")
                            .font(.scaled(.headline))
                        Spacer()
                        Button("Ask", systemImage: "sparkles") {
                            app.libraryAsk = LibraryAskRequest(question: query ?? "")
                        }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                    }
                    ForEach(hits) { hit in
                        HStack(alignment: .top, spacing: 12) {
                            VideoThumbnail(video: hit.video, cornerRadius: 8, width: 84, showsProgress: false)
                                .frame(width: 84)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(hit.video.title.isEmpty ? "Untitled Video" : hit.video.title)
                                .font(.scaled(.subheadline).weight(.semibold))
                                .lineLimit(2)
                            ForEach(hit.passages, id: \.self) { passage in
                                HStack(alignment: .top, spacing: 0) {
                                Button {
                                    app.play(hit.video, at: passage.start)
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
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(.rect)
                                }
                                .buttonStyle(.plain)
                                SaveMomentButton(video: hit.video, start: passage.start, quote: passage.text)
                                }
                            }
                            if hit.count > hit.passages.count {
                                Text("\(hit.count - hit.passages.count) more in this video")
                                    .font(.scaled(.caption2))
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.fill.quinary, in: .rect(cornerRadius: 14, style: .continuous))
                    }
                }
        .padding(.horizontal, VideoMetrics.side)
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

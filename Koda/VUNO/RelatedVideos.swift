import KodaCore
import SwiftUI

/// On a watch page: videos already read that talk about the same things, each with the moment, which
/// plays from there. It appears only when there are some.
struct RelatedInLibrary: View {
    let found: [TranscriptIndex.Excerpt]
    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("In Your Library", systemImage: "books.vertical")
                .font(.scaled(.headline))
            ForEach(found) { excerpt in
                Button {
                    app.play(excerpt.video, at: excerpt.start)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(excerpt.video.title.isEmpty ? "Untitled Video" : excerpt.video.title)
                            .font(.scaled(.subheadline).weight(.semibold))
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(VideoScrubber.format(excerpt.start))
                                .font(.scaled(.caption).monospacedDigit().weight(.medium))
                                .foregroundStyle(.tint)
                            Text(excerpt.text)
                                .font(.scaled(.footnote))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.fill.quinary, in: .rect(cornerRadius: 14, style: .continuous))
                    .contentShape(.rect(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

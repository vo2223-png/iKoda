import KodaCore
import SwiftUI

/// On a watch page: what Koda kept about the video, its summary and, when it has them, the main
/// points, each of which plays from where it is made. It appears only once the video has been
/// summarized.
struct VideoSummaryCard: View {
    let video: Video
    @Environment(AppModel.self) private var app

    var body: some View {
        if case .summary(let digest) = app.digests.status(video), !digest.summary.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Label("Summary", systemImage: "sparkles").font(.scaled(.headline))
                VStack(alignment: .leading, spacing: 10) {
                    if !digest.topic.isEmpty, digest.topic != "Other" {
                        Text(digest.topic)
                            .font(.scaled(.caption).weight(.medium))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(.fill.tertiary, in: .capsule)
                    }
                    Text(digest.summary).font(.scaled(.subheadline))
                    ForEach(digest.points, id: \.start) { point in
                        Button {
                            app.play(video, at: point.start)
                        } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Text(VideoScrubber.format(point.start))
                                    .font(.scaled(.caption).monospacedDigit().weight(.medium))
                                    .foregroundStyle(.tint)
                                    .frame(minWidth: 40, alignment: .leading)
                                Text(point.text)
                                    .font(.scaled(.footnote))
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.leading)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.fill.quinary, in: .rect(cornerRadius: 14, style: .continuous))
            }
        }
    }
}

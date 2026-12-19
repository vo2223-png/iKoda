import KodaCore
import SwiftUI

extension View {
    /// A video's long-press menu, with, on the iPhone and iPad, a peek above it at what Koda has kept
    /// about the video.
    func videoMenu(_ video: Video, offersHiding: Bool = false) -> some View {
        videoMenu(video, offersHiding: offersHiding) { EmptyView() }
    }

    /// With `extras` after the usual items: what only that list offers (Summarize, Remove).
    func videoMenu<Extras: View>(_ video: Video, offersHiding: Bool = false, @ViewBuilder extras: @escaping () -> Extras) -> some View {
        modifier(VideoMenu(video: video, offersHiding: offersHiding, extras: extras))
    }
}

private struct VideoMenu<Extras: View>: ViewModifier {
    let video: Video
    let offersHiding: Bool
    @ViewBuilder let extras: () -> Extras
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        #if os(iOS)
        // The peek is shown outside the page's own hierarchy, so it is given the app's shared objects again.
        content.contextMenu {
            VideoMenuItems(video: video, offersHiding: offersHiding)
            extras()
        } preview: {
            VideoPeek(video: video).appEnvironment(app)
        }
        #else
        content.contextMenu {
            VideoMenuItems(video: video, offersHiding: offersHiding)
            extras()
        }
        #endif
    }
}

/// The card above a video's long-press menu: the picture and title, and whatever is already kept
/// about it (topic and summary, chapter lines, saved moments). Nothing is fetched or made here, so
/// a video with nothing kept shows only its picture and title.
struct VideoPeek: View {
    let video: Video
    @Environment(AppModel.self) private var app
    @Environment(Library.self) private var library

    var body: some View {
        let digest = app.digests.digests[video.id].flatMap { $0.summary.isEmpty ? nil : $0 }
        let chapterLines = chapters
        let moments = library.savedMoments.filter { $0.video.id == video.id }.sorted { $0.start < $1.start }
        VStack(alignment: .leading, spacing: 0) {
            VideoThumbnail(video: video, cornerRadius: 0, width: 640)
            VStack(alignment: .leading, spacing: 8) {
                Text(video.title.isEmpty ? "Untitled Video" : video.title)
                    .font(.scaled(.headline))
                    .lineLimit(3)
                let facts = [video.channel?.name, video.views, video.published].compactMap { $0 }.joined(separator: " · ")
                if !facts.isEmpty {
                    Text(facts).font(.scaled(.caption)).foregroundStyle(.secondary).lineLimit(1)
                }
                if let digest {
                    if !digest.topic.isEmpty, digest.topic != "Other" {
                        Text(digest.topic)
                            .font(.scaled(.caption).weight(.medium))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(.fill.tertiary, in: .capsule)
                    }
                    Text(digest.summary)
                        .font(.scaled(.subheadline))
                        .foregroundStyle(.secondary)
                    if !digest.points.isEmpty {
                        section("Key points") {
                            ForEach(digest.points.prefix(4), id: \.start) { point in
                                row(point.start, point.text)
                            }
                        }
                    }
                }
                if !chapterLines.isEmpty {
                    section("Chapters") {
                        ForEach(chapterLines, id: \.start) { line in
                            row(line.start, line.text)
                        }
                    }
                }
                if let first = moments.first {
                    section(moments.count == 1 ? "1 saved moment" : "\(moments.count) saved moments") {
                        row(first.start, first.quote)
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: 320)
        .fixedSize(horizontal: false, vertical: true)
        .background(.background)
    }

    /// The first few chapters that have a line, when the lines were made for the chapters kept.
    private var chapters: [(start: TimeInterval, text: String)] {
        guard let kept = app.chapterDigests.kept[video.id] else { return [] }
        return kept.starts.indices.compactMap { index in
            kept.line(index).map { (kept.starts[index], $0) }
        }.prefix(3).map { $0 }
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.scaled(.caption).weight(.medium)).foregroundStyle(.tertiary)
            content()
        }
        .padding(.top, 4)
    }

    private func row(_ start: TimeInterval, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(VideoScrubber.format(start))
                .font(.scaled(.caption).monospacedDigit().weight(.medium))
                .foregroundStyle(.tint)
            Text(text)
                .font(.scaled(.footnote))
                .foregroundStyle(.secondary)
                .lineLimit(3)
        }
    }
}

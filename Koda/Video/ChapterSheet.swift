import KodaCore
import SwiftUI

/// Under the title on the iPhone: the chapter playing, with its number. A tap opens the chapters.
struct ChapterPill: View {
    let chapters: [VideoChapter]
    let playback: VideoPlayback
    let open: () -> Void

    var body: some View {
        let index = VideoChapter.index(in: chapters, at: playback.time) ?? 0
        Button(action: open) {
            HStack(spacing: 8) {
                Image(systemName: "list.bullet")
                    .foregroundStyle(.secondary)
                Text("\(index + 1) · \(chapters[index].title)")
                    .font(.scaled(.subheadline).weight(.semibold))
                    .lineLimit(1)
                    .contentTransition(.opacity)
                Image(systemName: "chevron.right")
                    .font(.scaled(.caption).weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(.fill.tertiary, in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .animation(.smooth, value: index)
        .accessibilityLabel("Chapter \(index + 1) of \(chapters.count), \(chapters[index].title)")
        .accessibilityHint("Shows all chapters")
    }
}

/// The video's chapters as a list, under the player so the video stays in sight. The one playing
/// is marked; a tap jumps there.
struct ChapterSheet: View {
    let chapters: [VideoChapter]
    let video: Video
    let playback: VideoPlayback
    let docked: PresentationDetent?
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var app
    @State private var detent: PresentationDetent

    init(chapters: [VideoChapter], video: Video, playback: VideoPlayback, docked: PresentationDetent?) {
        self.chapters = chapters
        self.video = video
        self.playback = playback
        self.docked = docked
        _detent = State(initialValue: docked ?? .medium)
    }

    var body: some View {
        let current = playback.current?.id == video.id ? VideoChapter.index(in: chapters, at: playback.time) : nil
        let lines = app.chapterDigests.summaries(for: video, chapters: chapters)
        NavigationStack {
            ScrollViewReader { proxy in
                List(Array(chapters.enumerated()), id: \.offset) { index, chapter in
                    Button {
                        playback.play(video, startingAt: chapter.start)
                    } label: {
                        row(chapter, line: lines?.line(index), isCurrent: index == current)
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(index == current ? Color.accentColor.opacity(0.12) : Color.clear)
                    .id(index)
                }
                .listStyle(.plain)
                .onAppear { if let current { proxy.scrollTo(current, anchor: .center) } }
            }
            .navigationTitle("Chapters")
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") { dismiss() }
                }
                ToolbarItem(placement: .cancellationAction) {
                    ChapterSummarizeButton(video: video, chapters: chapters, tracks: playback.current?.id == video.id ? playback.captionTracks : [])
                        .labelStyle(.iconOnly)
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            ChapterSummaryProgress(video: video).padding(.horizontal, 16)
        }
        .dockedUnderPlayer(docked, detent: $detent)
        .sensoryFeedback(.selection, trigger: current)
    }

    private func row(_ chapter: VideoChapter, line: String?, isCurrent: Bool) -> some View {
        HStack(spacing: 12) {
            Rectangle()
                .fill(.quaternary)
                .frame(width: 96, height: 54)
                .overlay {
                    if let thumbnail = chapter.thumbnail {
                        ArtworkView(artwork: thumbnail, size: 96, cornerRadius: 0, fillsFrame: true)
                    }
                }
                .clipShape(.rect(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(chapter.title)
                    .font(.scaled(.subheadline).weight(.semibold))
                    .foregroundStyle(isCurrent ? Color.accentColor : .primary)
                    .lineLimit(2)
                Text(isCurrent ? "\(VideoScrubber.format(chapter.start)) · Playing" : VideoScrubber.format(chapter.start))
                    .font(.scaled(.caption).monospacedDigit())
                    .foregroundStyle(.secondary)
                if let line {
                    Text(line)
                        .font(.scaled(.footnote))
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .padding(.top, 1)
                }
            }
            Spacer(minLength: 0)
            if isCurrent {
                Image(systemName: "waveform")
                    .symbolEffect(.variableColor.iterative, isActive: playback.isPlaying)
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
    }
}

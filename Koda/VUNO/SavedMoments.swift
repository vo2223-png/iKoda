import KodaCore
import SwiftUI

/// The bookmark on a passage of a video: keeps it in Saved Moments, or lets it go again.
struct SaveMomentButton: View {
    let video: Video
    let start: TimeInterval
    let quote: String
    @Environment(AppModel.self) private var app

    var body: some View {
        let saved = app.library.isSaved(video.id, at: start)
        Button {
            withAnimation(.snappy) {
                if saved {
                    app.library.removeMoment(video.id, at: start)
                } else {
                    app.library.saveMoment(video, at: start, quote: quote.trimmingCharacters(in: .whitespacesAndNewlines))
                }
            }
        } label: {
            Image(systemName: saved ? "bookmark.fill" : "bookmark")
                .font(.scaled(.body))
                .foregroundStyle(saved ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 40, height: 40)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.impact(weight: .light), trigger: saved)
        .accessibilityLabel(saved ? "Remove Saved Moment" : "Save Moment")
        .accessibilityHint(VideoScrubber.format(start))
    }
}

/// Everything kept from videos, under the video it came from: tap to play from there, add a
/// note, share all of it as Markdown.
struct SavedMomentsView: View {
    @Environment(AppModel.self) private var app
    @State private var editing: SavedMoment?
    @State private var draft = ""

    private var library: Library { app.library }

    /// Videos in the order their newest moment was saved; each one's moments by time in the video.
    private var groups: [(video: Video, moments: [SavedMoment])] {
        var order: [String] = []
        var byVideo: [String: [SavedMoment]] = [:]
        for moment in library.savedMoments {
            if byVideo[moment.video.id] == nil { order.append(moment.video.id) }
            byVideo[moment.video.id, default: []].append(moment)
        }
        return order.compactMap { id in
            guard let moments = byVideo[id], let video = moments.first?.video else { return nil }
            return (video, moments.sorted { $0.start < $1.start })
        }
    }

    var body: some View {
        List {
            ForEach(groups, id: \.video.id) { group in
                Section {
                    ForEach(group.moments) { moment in
                        MomentRow(moment: moment)
                            .contentShape(.rect)
                            .onTapGesture { app.play(moment.video, at: moment.start) }
                            .swipeActions(edge: .trailing) {
                                Button("Delete", systemImage: "trash", role: .destructive) {
                                    withAnimation { library.removeMoment(moment.id) }
                                }
                            }
                            .swipeActions(edge: .leading) {
                                Button("Note", systemImage: "square.and.pencil") { edit(moment) }.tint(.orange)
                            }
                            .contextMenu {
                                Button("Play from Here", systemImage: "play") { app.play(moment.video, at: moment.start) }
                                Button(moment.note.isEmpty ? "Add Note" : "Edit Note", systemImage: "square.and.pencil") { edit(moment) }
                                ShareLink(item: SavedMoment.markdown([moment])) { Label("Share", systemImage: "square.and.arrow.up") }
                                Button("Delete", systemImage: "trash", role: .destructive) {
                                    withAnimation { library.removeMoment(moment.id) }
                                }
                            }
                            .accessibilityElement(children: .combine)
                            .accessibilityAddTraits(.isButton)
                            .accessibilityHint("Plays from \(VideoScrubber.format(moment.start))")
                            .listRowBackground(Rectangle().fill(.fill.quinary))
                    }
                } header: {
                    VideoHeader(video: group.video)
                }
            }
        }
        .scrollContentBackground(.hidden)
        #if os(iOS)
        .listStyle(.insetGrouped)
        #else
        .listStyle(.inset)
        #endif
        .navigationTitle("Saved Moments")
        .overlay {
            if library.savedMoments.isEmpty {
                ContentUnavailableView("No Saved Moments", systemImage: "bookmark",
                                       description: Text("Tap the bookmark on a passage in a search result, an answer or a transcript to keep it here."))
            }
        }
        .toolbar {
            if !library.savedMoments.isEmpty {
                ShareLink(item: SavedMoment.markdown(library.savedMoments)) {
                    Label("Export as Markdown", systemImage: "square.and.arrow.up")
                }
            }
        }
        .alert("Note", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
            TextField("Why it matters", text: $draft, axis: .vertical)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                if let editing { library.setNote(draft, for: editing.id) }
            }
        }
        .animation(.smooth, value: library.savedMoments)
    }

    private func edit(_ moment: SavedMoment) {
        draft = moment.note
        editing = moment
    }
}

private struct VideoHeader: View {
    let video: Video

    /// Without its length, which would cover a thumbnail this small.
    private var thumbnailVideo: Video {
        var video = video
        video.duration = nil
        return video
    }

    var body: some View {
        HStack(spacing: 10) {
            VideoThumbnail(video: thumbnailVideo, cornerRadius: 6, width: 64, showsProgress: false)
                .frame(width: 64)
            VStack(alignment: .leading, spacing: 1) {
                Text(video.title.isEmpty ? "Untitled Video" : video.title)
                    .font(.scaled(.subheadline).weight(.semibold))
                    .foregroundStyle(Color.primary)
                    .lineLimit(2)
                if let channel = video.channel?.name {
                    Text(channel).font(.scaled(.caption)).foregroundStyle(Color.secondary).lineLimit(1)
                }
            }
        }
        .textCase(nil)
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

private struct MomentRow: View {
    let moment: SavedMoment

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(VideoScrubber.format(moment.start))
                .font(.scaled(.footnote).monospacedDigit().weight(.semibold))
                .foregroundStyle(.tint)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(.tint.opacity(0.14), in: .capsule)
            VStack(alignment: .leading, spacing: 5) {
                Text(moment.quote)
                    .font(.scaled(.callout))
                    .lineLimit(4)
                if !moment.note.isEmpty {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Image(systemName: "text.bubble")
                        Text(moment.note)
                    }
                    .font(.scaled(.footnote))
                    .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 3)
    }
}

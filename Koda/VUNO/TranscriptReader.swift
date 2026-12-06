import AVFoundation
import KodaCore
import SwiftUI

/// A video's transcript, read along with it, as Podcasts reads along with an episode: the
/// passage being spoken is bright (word by word when YouTube times every word), what was said is
/// grey, what's to come dimmer, and the reading follows the video until it's scrolled; Follow
/// Along brings it back. A passage plays the video from there. Search marks every match and
/// steps through them.
///
/// The text comes from the video's own YouTube caption tracks (Transcript.swift), loaded when
/// the reader first opens. Only the clock and the spoken passage read the playing time, so the
/// list itself redraws once per passage, not four times a second.
@MainActor
@Observable
final class TranscriptModel: Identifiable {
    let videoId: String
    let tracks: [CaptionTrack]
    private(set) var track: CaptionTrack?
    private(set) var state: LoadState<Transcript> = .loading
    /// The passage being spoken; nil before the first, or while another video plays.
    var current: Int?
    /// The reading moves with the video; scrolling stops it, Follow Along restarts it.
    var follows = true
    var query = "" {
        didSet { if query != oldValue { findMatches() } }
    }
    private(set) var matches: [Match] = []
    /// The match stepped to, highlighted brighter than the rest.
    private(set) var matchIndex = 0
    /// Bumped when a match is stepped to, for the list to scroll there.
    private(set) var matchJump = 0

    struct Match: Hashable {
        var paragraph: Int
        var range: Range<String.Index>
    }

    init(videoId: String, tracks: [CaptionTrack]) {
        self.videoId = videoId
        self.tracks = tracks
        track = CaptionTrack.preferred(in: tracks, languages: Locale.preferredLanguages)
    }

    func loadIfNeeded(music: YouTubeMusic) async {
        guard state.value == nil else { return }
        await load(music: music)
    }

    func load(music: YouTubeMusic) async {
        guard let track else { state = .failed("This video has no captions."); return }
        state = .loading
        do {
            let transcript = try await music.transcript(track)
            guard track == self.track else { return }
            state = .loaded(transcript)
            findMatches()
        } catch is CancellationError {
        } catch {
            guard track == self.track else { return }
            state = .failed(error.friendlyMessage)
        }
    }

    func select(_ track: CaptionTrack, music: YouTubeMusic) async {
        guard track != self.track else { return }
        self.track = track
        current = nil
        follows = true
        await load(music: music)
    }

    func step(by delta: Int) {
        guard !matches.isEmpty else { return }
        matchIndex = (matchIndex + delta + matches.count) % matches.count
        follows = false
        matchJump += 1
    }

    var currentMatch: Match? { matches.indices.contains(matchIndex) ? matches[matchIndex] : nil }

    /// Every match in every passage, folding case and accents, as Podcasts' search finds them.
    private func findMatches() {
        let needle = query.trimmingCharacters(in: .whitespaces)
        guard let transcript = state.value, !needle.isEmpty else {
            matches = []
            matchIndex = 0
            return
        }
        var found: [Match] = []
        for paragraph in transcript.paragraphs {
            let text = paragraph.text
            var from = text.startIndex
            while let range = text.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive], range: from..<text.endIndex) {
                found.append(Match(paragraph: paragraph.id, range: range))
                from = range.upperBound
            }
        }
        matches = found
        // The first match from the passage being spoken on, so a search starts where you are.
        matchIndex = found.firstIndex { $0.paragraph >= (current ?? 0) } ?? 0
        if !found.isEmpty {
            follows = false
            matchJump += 1
        }
    }
}

// MARK: - The reading

/// The list of passages, following the video. Used by the sheet (iPhone, narrow Mac windows) and
/// the Mac's side column.
struct TranscriptReader: View {
    let model: TranscriptModel
    let video: Video
    let playback: VideoPlayback
    /// Space either side of the text: the sheet's margin, none in the Mac's column (its page
    /// already has one).
    var inset: CGFloat = 22
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var position = ScrollPosition(idType: Int.self)

    var body: some View {
        Group {
            switch model.state {
            case .loading:
                list(Self.placeholder, isWordTimed: false)
                    .loadingPlaceholder()
            case .failed(let message):
                ContentUnavailableView {
                    Label("Couldn't Load Transcript", systemImage: "quote.bubble")
                } description: {
                    Text(message)
                } actions: {
                    Button("Try Again") { Task { await model.load(music: app.music) } }.buttonStyle(.glass)
                }
            case .loaded(let transcript):
                list(transcript.paragraphs, isWordTimed: transcript.isWordTimed)
                    .background {
                        TranscriptClock(model: model, transcript: transcript, playback: playback)
                    }
            }
        }
        .task { await model.loadIfNeeded(music: app.music) }
    }

    private func list(_ paragraphs: [TranscriptParagraph], isWordTimed: Bool) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Platform.isMac ? 18 : 22) {
                ForEach(paragraphs) { paragraph in
                    TranscriptParagraphRow(paragraph: paragraph, model: model, playback: playback,
                                           isWordTimed: isWordTimed, play: { play(from: paragraph) })
                        .id(paragraph.id)
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, inset)
            .padding(.top, 8)
            .padding(.bottom, 80)
        }
        .scrollPosition($position)
        .scrollIndicators(.hidden)
        // A finger on the list takes the reading from the video.
        .onScrollPhaseChange { _, phase in
            if phase == .interacting { model.follows = false }
        }
        .overlay(alignment: .bottom) {
            if !model.follows, model.current != nil {
                Button {
                    model.follows = true
                    scrollToCurrent(animated: true)
                } label: {
                    Label("Follow Along", systemImage: "arrow.down")
                        .font(.scaled(.subheadline).weight(.semibold))
                        .padding(.horizontal, 16)
                        .frame(height: 40)
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .capsule)
                .padding(.bottom, 16)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.smooth, value: model.follows)
        .onChange(of: model.current) {
            if model.follows { scrollToCurrent(animated: true) }
        }
        .onChange(of: model.matchJump) {
            guard let match = model.currentMatch else { return }
            withAnimation(reduceMotion ? nil : .smooth) {
                position.scrollTo(id: match.paragraph, anchor: Self.anchor)
            }
        }
        .onAppear { scrollToCurrent(animated: false) }
    }

    /// The spoken passage rests a little below the top, with what was just said above it.
    private static let anchor = UnitPoint(x: 0.5, y: 0.18)

    private func scrollToCurrent(animated: Bool) {
        guard let current = model.current else { return }
        withAnimation(animated && !reduceMotion ? .smooth(duration: 0.5) : nil) {
            position.scrollTo(id: current, anchor: Self.anchor)
        }
    }

    private func play(from paragraph: TranscriptParagraph) {
        model.follows = true
        if playback.current?.id == video.id, playback.player.currentItem != nil {
            playback.seek(to: paragraph.start)
            playback.resume()
        } else {
            playback.play(video, startingAt: paragraph.start)
        }
    }

    /// The loaded layout's shape while the text comes.
    private static let placeholder: [TranscriptParagraph] = (0..<5).map { index in
        let words = "A passage of the transcript that runs to a few lines while the captions load from YouTube"
            .split(separator: " ").map { TranscriptWord(text: String($0), start: 0) }
        return TranscriptParagraph(id: index, start: TimeInterval(index * 15), end: TimeInterval(index * 15 + 15), words: words)
    }
}

/// Reads the playing time and moves `model.current` when the spoken passage changes, so only
/// this empty view redraws with the clock.
private struct TranscriptClock: View {
    let model: TranscriptModel
    let transcript: Transcript
    let playback: VideoPlayback

    var body: some View {
        let index = playback.current?.id == model.videoId ? transcript.paragraphIndex(at: playback.time) : nil
        Color.clear
            .onChange(of: index, initial: true) { _, index in
                if model.current != index { model.current = index }
            }
    }
}

private struct TranscriptParagraphRow: View {
    let paragraph: TranscriptParagraph
    let model: TranscriptModel
    let playback: VideoPlayback
    let isWordTimed: Bool
    let play: () -> Void

    private enum Place { case past, current, future }

    private var place: Place {
        guard let current = model.current else { return .future }
        return paragraph.id < current ? .past : paragraph.id == current ? .current : .future
    }

    var body: some View {
        Button(action: play) {
            VStack(alignment: .leading, spacing: 4) {
                Text(VideoScrubber.format(paragraph.start))
                    .font(.scaled(.caption).monospacedDigit())
                    .foregroundStyle(.tertiary)
                Group {
                    if place == .current, isWordTimed {
                        SpokenText(paragraph: paragraph, model: model, playback: playback)
                    } else {
                        Text(TranscriptText.marked(paragraph, model: model))
                            .foregroundStyle(place == .current ? AnyShapeStyle(.primary)
                                             : place == .past ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tertiary))
                    }
                }
                .font(Platform.isMac ? .scaled(.title3).weight(.semibold) : .scaled(.title3).weight(.semibold))
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .animation(.smooth, value: place)
        .contextMenu {
            Button("Play from Here", systemImage: "play", action: play)
            Button("Copy", systemImage: "doc.on.doc") { PlatformImages.copy(paragraph.text) }
            ShareLink(item: paragraph.text) { Label("Share", systemImage: "square.and.arrow.up") }
        }
        .accessibilityLabel(paragraph.text)
        .accessibilityHint("Plays from \(VideoScrubber.format(paragraph.start))")
    }
}

/// The spoken passage, lit word by word as the video reaches each one. The only row that reads
/// the playing time.
private struct SpokenText: View {
    let paragraph: TranscriptParagraph
    let model: TranscriptModel
    let playback: VideoPlayback

    var body: some View {
        let spoken = paragraph.spokenWords(at: playback.time)
        let (said, ahead) = TranscriptText.split(TranscriptText.marked(paragraph, model: model), paragraph: paragraph, at: spoken)
        Text("\(Text(said).foregroundStyle(.primary))\(Text(ahead).foregroundStyle(.secondary))")
            .animation(.easeOut(duration: 0.2), value: spoken)
    }
}

enum TranscriptText {
    /// A passage's text with its search matches marked; the match stepped to is brighter.
    static func marked(_ paragraph: TranscriptParagraph, model: TranscriptModel) -> AttributedString {
        let text = paragraph.text
        var attributed = AttributedString(text)
        let current = model.currentMatch
        for match in model.matches where match.paragraph == paragraph.id {
            guard let lower = AttributedString.Index(match.range.lowerBound, within: attributed),
                  let upper = AttributedString.Index(match.range.upperBound, within: attributed) else { continue }
            attributed[lower..<upper].backgroundColor = .yellow.opacity(match == current ? 0.8 : 0.3)
            // Light text on the bright mark all but vanished in dark mode.
            if match == current { attributed[lower..<upper].foregroundColor = .black }
        }
        return attributed
    }

    /// The text cut after its first `words` words: said, and still to come.
    static func split(_ attributed: AttributedString, paragraph: TranscriptParagraph, at words: Int) -> (AttributedString, AttributedString) {
        guard words > 0 else { return (AttributedString(), attributed) }
        guard words < paragraph.words.count else { return (attributed, AttributedString()) }
        // Words are joined by single spaces: the cut is after the spoken words and their spaces.
        let offset = paragraph.words.prefix(words).reduce(0) { $0 + $1.text.count + 1 }
        let cut = attributed.characters.index(attributed.startIndex, offsetBy: min(offset, attributed.characters.count))
        return (AttributedString(attributed[..<cut]), AttributedString(attributed[cut...]))
    }
}

// MARK: - The sheet

/// The transcript as a sheet of the watch page: under the player on the iPhone, where the video
/// plays on above it, as the comments and the queue rest; pulled up it covers the page.
struct TranscriptSheet: View {
    let model: TranscriptModel
    let video: Video
    let playback: VideoPlayback
    let docked: PresentationDetent?
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var detent: PresentationDetent
    @State private var isSearching = false

    init(model: TranscriptModel, video: Video, playback: VideoPlayback, docked: PresentationDetent?) {
        self.model = model
        self.video = video
        self.playback = playback
        self.docked = docked
        _detent = State(initialValue: docked ?? .medium)
    }

    var body: some View {
        if Platform.isMac { macBody } else { phoneBody }
    }

    /// A Mac sheet has no bar of its own to search from, and a `.searchable` in it took over the
    /// window's toolbar field: a title row with Done, then the column's own search field.
    private var macBody: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Transcript").font(.scaled(.title3).bold())
                    Text(model.track?.name ?? "")
                        .font(.scaled(.subheadline))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            MacTranscriptColumn(model: model, video: video, playback: playback)
        }
        .padding([.top, .horizontal], 24)
        .frame(minWidth: 560, idealWidth: 620, minHeight: 640)
    }

    private var phoneBody: some View {
        @Bindable var model = model
        return NavigationStack {
            TranscriptReader(model: model, video: video, playback: playback)
                .navigationTitle("Transcript")
                .navigationSubtitle(subtitle)
                .toolbarTitleDisplayMode(.inline)
                .searchable(text: $model.query, isPresented: $isSearching, prompt: "Search Transcript")
                .toolbar {
                    if !model.matches.isEmpty {
                        ToolbarItemGroup(placement: .primaryAction) {
                            Button("Previous Match", systemImage: "chevron.up") { model.step(by: -1) }
                            Button("Next Match", systemImage: "chevron.down") { model.step(by: 1) }
                        }
                    } else {
                        if model.tracks.count > 1 {
                            ToolbarItem(placement: .primaryAction) { TranscriptLanguageMenu(model: model) }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done", systemImage: "checkmark") { dismiss() }
                        }
                    }
                }
        }
        .dockedUnderPlayer(docked, detent: $detent)
        // The keyboard would leave a docked sheet a sliver.
        .onChange(of: isSearching) { _, searching in
            if searching { detent = .large }
        }
    }

    private var subtitle: String {
        if !model.query.trimmingCharacters(in: .whitespaces).isEmpty {
            return model.matches.isEmpty ? "No Matches" : "\(model.matchIndex + 1) of \(model.matches.count)"
        }
        return model.track?.name ?? ""
    }
}

/// The caption languages a video has, shown only when it has more than one.
struct TranscriptLanguageMenu: View {
    let model: TranscriptModel
    @Environment(AppModel.self) private var app

    var body: some View {
        Menu {
            Picker("Language", selection: Binding(get: { model.track }, set: { track in
                guard let track else { return }
                Task { await model.select(track, music: app.music) }
            })) {
                ForEach(model.tracks) { track in
                    Text(track.name).tag(Optional(track))
                }
            }
            .pickerStyle(.inline)
        } label: {
            Label("Language", systemImage: "globe")
        }
    }
}

// MARK: - The Mac's side column

/// The transcript in the watch page's side column on the Mac, beside Up Next: a search field
/// (⌘F) over the reading.
struct MacTranscriptColumn: View {
    let model: TranscriptModel
    let video: Video
    let playback: VideoPlayback
    @FocusState private var searchFocused: Bool

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                TextField("Search Transcript", text: $model.query)
                    .textFieldStyle(.roundedBorder)
                    .focused($searchFocused)
                    .onSubmit { model.step(by: 1) }
                if !model.matches.isEmpty {
                    Text("\(model.matchIndex + 1) of \(model.matches.count)")
                        .font(.scaled(.caption).monospacedDigit())
                        .foregroundStyle(.secondary)
                    ControlGroup {
                        Button("Previous Match", systemImage: "chevron.up") { model.step(by: -1) }
                        Button("Next Match", systemImage: "chevron.down") { model.step(by: 1) }
                    }
                    .labelStyle(.iconOnly)
                    .fixedSize()
                }
                if model.tracks.count > 1 {
                    TranscriptLanguageMenu(model: model)
                        .labelStyle(.iconOnly)
                        .fixedSize()
                }
            }
            TranscriptReader(model: model, video: video, playback: playback, inset: 0)
        }
        .background {
            Button("Find in Transcript") { searchFocused = true }
                .keyboardShortcut("f")
                .hidden()
        }
    }
}

enum WatchSideColumn: Hashable {
    case upNext, transcript
}

/// The side column of a wide Mac watch page: Up Next, or with captions on offer a segmented
/// Up Next | Transcript switch over whichever is chosen, as Music's inspector switches Lyrics
/// and Up Next.
struct WatchSideColumnView<UpNext: View>: View {
    @Binding var selection: WatchSideColumn
    let transcript: TranscriptModel?
    let video: Video
    let playback: VideoPlayback
    let offersTranscript: Bool
    let openTranscript: () -> Void
    @ViewBuilder let upNext: UpNext

    var body: some View {
        VStack(spacing: 0) {
            if offersTranscript {
                Picker("Show", selection: $selection) {
                    Text("Up Next").tag(WatchSideColumn.upNext)
                    Text("Transcript").tag(WatchSideColumn.transcript)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(.top, 20)
                .padding(.trailing, MacMetrics.gutter)
            }
            if offersTranscript, selection == .transcript, let transcript {
                MacTranscriptColumn(model: transcript, video: video, playback: playback)
                    .padding(.top, 16)
                    .padding(.trailing, MacMetrics.gutter)
            } else {
                ScrollView {
                    upNext.padding(.vertical, 20).padding(.trailing, MacMetrics.gutter)
                }
            }
        }
        .onChange(of: selection) { _, selection in
            if selection == .transcript, transcript == nil { openTranscript() }
        }
    }
}

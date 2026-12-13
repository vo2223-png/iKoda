import AVFoundation
import KodaCore
import NaturalLanguage
import OSLog
import SwiftUI
import Translation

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
    /// The language the reader is translated into, on this device (Apple's Translation), or nil
    /// while it reads the track as YouTube has it. YouTube's own machine translations need a
    /// token Koda doesn't have.
    private(set) var translatesInto: Locale.Language?
    /// Asks the view's `translationTask` to translate the passages.
    var translationRequest: TranslationSession.Configuration?
    /// The transcript in the translated language: the same passages and times, its words timed by
    /// estimate (a translation has no word times of its own). Built off the main actor, where the
    /// passages are translated, so a long transcript arriving never holds up the page.
    private(set) var translated: Transcript? {
        didSet { findMatches() }
    }
    /// What the reader shows: the translation once it's there, else the track.
    var shown: Transcript? { translated ?? state.value }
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

    /// Told each time the track's own text arrives, so it can be kept for searching later.
    @ObservationIgnored var onLoaded: ((Transcript) -> Void)?

    init(videoId: String, tracks: [CaptionTrack], onLoaded: ((Transcript) -> Void)? = nil) {
        self.videoId = videoId
        self.tracks = tracks
        self.onLoaded = onLoaded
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
            onLoaded?(transcript)
            // A translation was asked for before the text came: it can start now.
            if let target = translatesInto, translationRequest == nil { translate(into: target) }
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
        stopTranslating()
        await load(music: music)
    }

    /// Whether a track in `language` can be read in the listener's: another language, in a pair
    /// Translation supports.
    static func canTranslate(_ track: CaptionTrack?, into target: Locale.Language) async -> Bool {
        guard let track else { return false }
        let source = Locale.Language(identifier: track.languageCode)
        guard source.languageCode != target.languageCode else { return false }
        return await LanguageAvailability().status(from: source, to: target) != .unsupported
    }

    func translate(into target: Locale.Language) {
        guard let track, state.value != nil else { return }
        translatesInto = target
        translationRequest = TranslationSession.Configuration(source: Locale.Language(identifier: track.languageCode), target: target)
    }

    func stopTranslating() {
        translatesInto = nil
        translationRequest = nil
        translated = nil
    }

    /// Where a translation attempt ended with nothing: back to the track as it is.
    func translationFailed() {
        TranslationLog.logger.error("No passage of the transcript translated")
        stopTranslating()
    }

    /// The passages with their translated text. A translation has no word times of its own (it
    /// reorders words), so on a track that has them the words are spread over the time the passage
    /// was spoken, by length: the fill sweeps through at the speaker's pace, close to where they are
    /// but never exact.
    nonisolated private static func translate(_ transcript: Transcript, with texts: [Int: String]) -> Transcript? {
        var transcript = transcript
        guard !texts.isEmpty else { return nil }
        let timed = transcript.isWordTimed
        transcript.paragraphs = transcript.paragraphs.map { paragraph in
            guard let text = texts[paragraph.id] else { return paragraph }
            let pieces = pieces(of: text)
            guard !pieces.isEmpty else { return paragraph }
            let begin = timed ? (paragraph.words.first?.start ?? paragraph.start) : paragraph.start
            let span = timed ? max(paragraph.end - begin, 0) : 0
            let weights = pieces.map { Double($0.count + 1) }
            let total = weights.reduce(0, +)
            var passed = 0.0
            let words = zip(pieces, weights).map { piece, weight in
                defer { passed += weight }
                return TranscriptWord(text: piece, start: begin + span * passed / total)
            }
            return TranscriptParagraph(id: paragraph.id, start: paragraph.start, end: paragraph.end, words: words)
        }
        return transcript
    }

    /// Text cut into the pieces that light one at a time: its words, and where a word is too long
    /// to be one (Japanese and Chinese have no spaces) the pieces the system's tokenizer finds, each
    /// keeping the punctuation after it.
    nonisolated private static func pieces(of text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace).flatMap { word -> [String] in
            guard word.count > 12 else { return [String(word)] }
            // The tokenizer's positions belong to its own string, not to the substring's source.
            let string = String(word)
            let tokenizer = NLTokenizer(unit: .word)
            tokenizer.string = string
            var starts = tokenizer.tokens(for: string.startIndex..<string.endIndex).map(\.lowerBound)
            guard starts.count > 1 else { return [string] }
            // Leading punctuation belongs to the first piece.
            starts[0] = string.startIndex
            let ends = starts.dropFirst() + [string.endIndex]
            return zip(starts, ends).map { String(string[$0..<$1]) }
        }
    }

    /// The session is the system's and isn't sendable, so the passages are translated outside the
    /// main actor, in a closure made here, and only the results come back to it.
    nonisolated static func translator(_ original: Transcript, model: TranscriptModel) -> @concurrent (TranslationSession) async -> Void {
        let texts = original.paragraphs.map { ($0.id, $0.text) }
        return { @concurrent session in
            let requests = texts.filter { !$0.1.trimmingCharacters(in: .whitespaces).isEmpty }
                .map { TranslationSession.Request(sourceText: $0.1, clientIdentifier: String($0.0)) }
            var found: [Int: String] = [:]
            do {
                for response in try await session.translations(from: requests) {
                    if let id = response.clientIdentifier.flatMap(Int.init) { found[id] = response.targetText }
                }
            } catch is CancellationError {
                return
            } catch {
                // One passage the model can't take fails the whole batch, so go one by one.
                TranslationLog.logger.error("Transcript batch failed: \(String(describing: error), privacy: .public)")
                for request in requests {
                    guard let response = try? await session.translate(request.sourceText),
                          let id = request.clientIdentifier.flatMap(Int.init) else { continue }
                    found[id] = response.targetText
                }
            }
            let translated = translate(original, with: found)
            await MainActor.run {
                if let translated {
                    withAnimation(.smooth) { model.translated = translated }
                } else {
                    model.translationFailed()
                }
            }
        }
    }

    func step(by delta: Int) {
        guard !matches.isEmpty else { return }
        matchIndex = (matchIndex + delta + matches.count) % matches.count
        follows = false
        matchJump += 1
    }

    /// When each passage holding a match starts, for marking them on the video's timeline.
    var matchTimes: [TimeInterval] {
        guard let transcript = shown else { return [] }
        let holding = Set(matches.map(\.paragraph))
        return transcript.paragraphs.filter { holding.contains($0.id) }.map(\.start)
    }

    var currentMatch: Match? { matches.indices.contains(matchIndex) ? matches[matchIndex] : nil }
    /// A passage holding matches stays still while spoken, so its marks can be read.
    func hasMatches(in paragraph: TranscriptParagraph) -> Bool { matches.contains { $0.paragraph == paragraph.id } }

    /// Every match in every passage, folding case and accents, as Podcasts' search finds them.
    private func findMatches() {
        let needle = query.trimmingCharacters(in: .whitespaces)
        guard let transcript = shown, !needle.isEmpty else {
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
            case .loaded(let original):
                let transcript = model.shown ?? original
                list(transcript.paragraphs, isWordTimed: transcript.isWordTimed)
                    .background {
                        TranscriptClock(model: model, transcript: transcript, playback: playback)
                    }
                    .translationTask(model.translationRequest, action: TranscriptModel.translator(original, model: model))
            }
        }
        .task { await model.loadIfNeeded(music: app.music) }
    }

    private func list(_ paragraphs: [TranscriptParagraph], isWordTimed: Bool) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Platform.isMac ? 18 : 22) {
                ForEach(paragraphs) { paragraph in
                    TranscriptParagraphRow(video: video, paragraph: paragraph, model: model, playback: playback,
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
        // The matches also show on the video's timeline, while this video is the one playing.
        .onChange(of: model.matches) {
            playback.searchMarks = playback.current?.id == model.videoId ? model.matchTimes : []
        }
        .onDisappear { playback.searchMarks = [] }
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
    let video: Video
    @Environment(AppModel.self) private var app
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

    static let font = Font.scaled(.title3).weight(.semibold)
    /// A space in that font, a quarter of its size, as the lyrics measure theirs.
    @ScaledMetric(relativeTo: .title3) private var phoneSpacing: CGFloat = 5
    private var spacing: CGFloat { Platform.isMac ? CGFloat(5).scaled : phoneSpacing }

    private var style: AnyShapeStyle {
        switch place {
        case .current: AnyShapeStyle(.primary)
        case .past: AnyShapeStyle(.secondary)
        case .future: AnyShapeStyle(.tertiary)
        }
    }

    var body: some View {
        Button(action: play) {
            VStack(alignment: .leading, spacing: 4) {
                Text(VideoScrubber.format(paragraph.start))
                    .font(.scaled(.caption).monospacedDigit())
                    .foregroundStyle(.tertiary)
                Group {
                    if isWordTimed {
                        // Word by word in the lyrics' layout, resting or spoken, so the lines break
                        // the same way when a passage becomes the spoken one. The two swap at once,
                        // as sung lyrics do: a crossfade lit the whole passage before it filled.
                        if place == .current, !model.hasMatches(in: paragraph) {
                            SpokenText(paragraph: paragraph, playback: playback, spacing: spacing)
                                .transition(.identity)
                        } else {
                            WordFlow(spacing: spacing) {
                                ForEach(Array(TranscriptText.words(paragraph, model: model).enumerated()), id: \.offset) { _, word in
                                    Text(word)
                                }
                            }
                            .foregroundStyle(style)
                            .transition(.identity)
                        }
                    } else {
                        Text(TranscriptText.marked(paragraph, model: model))
                            .foregroundStyle(style)
                            .multilineTextAlignment(.leading)
                    }
                }
                .font(Self.font)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .animation(.smooth, value: place)
        .contextMenu {
            Button("Play from Here", systemImage: "play", action: play)
            let saved = app.library.isSaved(video.id, at: paragraph.start)
            Button(saved ? "Remove Saved Moment" : "Save Moment", systemImage: saved ? "bookmark.slash" : "bookmark") {
                if saved {
                    app.library.removeMoment(video.id, at: paragraph.start)
                } else {
                    app.library.saveMoment(video, at: paragraph.start, quote: paragraph.text)
                }
            }
            Button("Copy", systemImage: "doc.on.doc") { PlatformImages.copy(paragraph.text) }
            ShareLink(item: paragraph.text) { Label("Share", systemImage: "square.and.arrow.up") }
        }
        .accessibilityLabel(paragraph.text)
        .accessibilityHint("Plays from \(VideoScrubber.format(paragraph.start))")
    }
}

/// The spoken passage, lit word by word with the lyrics' own fill, redrawn every frame from the
/// player's clock while the video plays (the page's time ticks only four times a second). The
/// only row that follows the playing time.
private struct SpokenText: View {
    let words: [LyricWord]
    let playback: VideoPlayback
    let spacing: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(paragraph: TranscriptParagraph, playback: VideoPlayback, spacing: CGFloat) {
        // Speech has only start times: a word lasts until the next begins, never more than a
        // second, so a pause after it doesn't drag its fill.
        words = paragraph.words.indices.map { index in
            let word = paragraph.words[index]
            let next = index + 1 < paragraph.words.count ? paragraph.words[index + 1].start : paragraph.end
            return LyricWord(text: word.text, start: word.start, end: min(max(next, word.start), word.start + 1))
        }
        self.playback = playback
        self.spacing = spacing
    }

    var body: some View {
        TimelineView(.animation(paused: !playback.isPlaying)) { _ in
            let time = playback.player.currentTime().seconds
            WordFlow(spacing: spacing) {
                ForEach(Array(words.enumerated()), id: \.offset) { _, word in
                    KaraokeWord(word: word, time: time, font: TranscriptParagraphRow.font, lift: reduceMotion ? 0 : 2.5, swells: false)
                }
            }
        }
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

    /// The marked text cut into its words, each keeping its marks, for a word-by-word layout.
    static func words(_ paragraph: TranscriptParagraph, model: TranscriptModel) -> [AttributedString] {
        let marked = marked(paragraph, model: model)
        var start = marked.startIndex
        return paragraph.words.map { word in
            // Words are joined by single spaces.
            let end = marked.characters.index(start, offsetBy: word.text.count)
            defer { if end < marked.endIndex { start = marked.characters.index(after: end) } }
            return AttributedString(marked[start..<end])
        }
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
                CopyTranscriptButton(model: model)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glass)
                    .fixedSize()
                TranscriptLanguageMenu(model: model)
                    .labelStyle(.iconOnly)
                    .menuStyle(.button)
                    .buttonStyle(.glass)
                    .fixedSize()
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
                    // The language sits top right whatever else the bar holds, as a glass button.
                    ToolbarItem(placement: .primaryAction) { TranscriptLanguageMenu(model: model) }
                    ToolbarItem(placement: .primaryAction) { CopyTranscriptButton(model: model) }
                    if !model.matches.isEmpty {
                        ToolbarItemGroup(placement: .primaryAction) {
                            Button("Previous Match", systemImage: "chevron.up") { model.step(by: -1) }
                            Button("Next Match", systemImage: "chevron.down") { model.step(by: 1) }
                        }
                    } else {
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

/// Puts the whole transcript on the clipboard: as it's shown, so a translation copies translated.
struct CopyTranscriptButton: View {
    let model: TranscriptModel
    @State private var copies = 0

    var body: some View {
        Button("Copy Transcript", systemImage: "doc.on.doc") {
            guard let transcript = model.shown else { return }
            PlatformImages.copy(transcript.plainText)
            copies += 1
        }
        .symbolEffect(.bounce, value: copies)
        .sensoryFeedback(.success, trigger: copies)
        .disabled(model.shown == nil)
    }
}

/// The caption languages a video has, the one being read ticked, and below them, when the track
/// is in another language than the listener's, a switch that translates it on this device
/// (Apple's Translation; YouTube's own translations answer 429 without a PO token).
struct TranscriptLanguageMenu: View {
    let model: TranscriptModel
    @Environment(AppModel.self) private var app
    @State private var canTranslate = false

    private var target: Locale.Language { SyncedLyrics.listenerLanguage }

    private var targetName: String {
        let code = target.languageCode?.identifier ?? "en"
        return Locale.current.localizedString(forLanguageCode: code) ?? code
    }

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
            if canTranslate {
                Section {
                    Toggle(isOn: Binding(get: { model.translatesInto != nil }, set: { on in
                        if on { model.translate(into: target) } else { model.stopTranslating() }
                    })) {
                        Label("Translate to \(targetName)", systemImage: "translate")
                    }
                }
            }
        } label: {
            Label("Language", systemImage: "translate")
        }
        .task(id: model.track) { canTranslate = await TranscriptModel.canTranslate(model.track, into: target) }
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
                TranscriptLanguageMenu(model: model)
                    .labelStyle(.iconOnly)
                    .fixedSize()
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
    case upNext, transcript, ask
}

/// The side column of a wide Mac watch page: Up Next, or with captions on offer a segmented
/// Up Next | Transcript (| Ask, with Apple Intelligence) switch over whichever is chosen, as
/// Music's inspector switches Lyrics and Up Next.
struct WatchSideColumnView<UpNext: View>: View {
    @Binding var selection: WatchSideColumn
    let transcript: TranscriptModel?
    let ask: AskModel?
    let video: Video
    let playback: VideoPlayback
    let offersTranscript: Bool
    let offersAsk: Bool
    let openTranscript: () -> Void
    let openAsk: () -> Void
    @ViewBuilder let upNext: UpNext

    var body: some View {
        VStack(spacing: 0) {
            if offersTranscript {
                Picker("Show", selection: $selection) {
                    Text("Up Next").tag(WatchSideColumn.upNext)
                    Text("Transcript").tag(WatchSideColumn.transcript)
                    if offersAsk {
                        Text("Ask").tag(WatchSideColumn.ask)
                    }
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
            } else if offersAsk, selection == .ask, let ask {
                AskVideoView(model: ask, video: video, playback: playback, inset: 0)
                    .padding(.trailing, MacMetrics.gutter)
            } else {
                ScrollView {
                    upNext.padding(.vertical, 20).padding(.trailing, MacMetrics.gutter)
                }
            }
        }
        .onChange(of: selection) { _, selection in
            if selection == .transcript, transcript == nil { openTranscript() }
            if selection == .ask, ask == nil { openAsk() }
        }
    }
}

import KodaCore
import SwiftUI

/// The transcript on a glass sheet over the video, read along with it as on the iPhone: the passage
/// being spoken is bright and fills word by word when YouTube times every word, what was said is
/// grey and what's to come dimmer. It follows the video until the remote moves off the spoken line;
/// Follow Along brings it back. Selecting a line plays from there. A search leaves only the lines that
/// match. Other caption languages can be read, or the paired AI provider asked to translate: Apple's
/// Translation, which the iPhone uses, isn't on tvOS.
struct TVTranscriptSheet: View {
    let video: Video
    let control: TVPlayerControl
    @Environment(TVModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase = Phase.loading
    @State private var sponsors: [ClosedRange<TimeInterval>] = []
    @State private var follows = true
    @State private var shown = false
    @FocusState private var focused: Int?
    @FocusState private var isSearchFocused: Bool
    /// The time of the moment just saved, so the button can say so.
    @State private var saved: TimeInterval?

    @State private var query = ""
    /// The lines that hold the search, or nil without one.
    @State private var matches: Set<Int>?
    /// The line chosen from the search, to go to once the whole transcript is back.
    @State private var found: Int?
    @State private var tracks: [CaptionTrack] = []
    @State private var translation: Translation?
    @State private var translating: Task<Void, Never>?
    @State private var notice: String?

    /// What is translated so far; the batches come one by one, the spoken passage's first.
    private struct Translation {
        var texts: [Int: String] = [:]
        var transcript: Transcript?
        var done = 0
        var total: Int
    }

    private enum Phase { case loading, ready(Transcript), noCaptions, failed(String) }
    private static let width: CGFloat = 680
    private static let restingPlace = UnitPoint(x: 0.5, y: 0.35)

    var body: some View {
        content
            .frame(width: Self.width)
            .frame(maxHeight: .infinity)
            // Tinted, so the words stay readable over a bright picture.
            .glassEffect(.regular.tint(.black.opacity(0.4)), in: .rect(cornerRadius: 44))
            .padding(.vertical, 50).padding(.trailing, 60)
            .offset(x: shown || reduceMotion ? 0 : Self.width + 80)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .ignoresSafeArea()
            .environment(\.colorScheme, .dark)
            // The sheet is in front of the player, so the remote's button no longer reaches it.
            .onPlayPauseCommand { control.togglePlayback() }
            .onAppear { withAnimation(.smooth(duration: 0.45)) { shown = true } }
            .onDisappear { translating?.cancel() }
    }

    @ViewBuilder private var content: some View {
        switch phase {
        case .loading: TVStatus(message: nil).task { await load() }
        case .noCaptions: TVStatus(message: "This video has no captions to read.")
        case .failed(let message): TVStatus(message: message) { Task { await load() } }
        case .ready(let transcript): ready(translation?.transcript ?? transcript, original: transcript)
        }
    }

    private func ready(_ transcript: Transcript, original: Transcript) -> some View {
        let current = transcript.paragraphIndex(at: control.time)
        return ScrollViewReader { proxy in
            VStack(alignment: .leading, spacing: 0) {
                header(transcript, original: original, current: current)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        if matches?.isEmpty == true { Text("Nothing here matches “\(query)”.").foregroundStyle(.secondary).padding(20) }
                        ForEach(transcript.paragraphs.filter { matches?.contains($0.id) ?? true }) { paragraph in
                            row(paragraph, current: current, isWordTimed: transcript.isWordTimed)
                        }
                    }
                    .padding(.horizontal, 24).padding(.vertical, 40)
                }
                .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.07),
                                             .init(color: .black, location: 0.92), .init(color: .clear, location: 1)],
                                     startPoint: .top, endPoint: .bottom))
                .focusSection()
                // The controls above and the button below are past every other line, so Right goes to the
                // search, and Left brings the video's line back.
                .onMoveCommand { direction in
                    if direction == .right { isSearchFocused = true }
                    if direction == .left, !follows, matches == nil, let current { follow(current, proxy) }
                }
                if !follows, matches == nil, let current {
                    Button("Follow Along", systemImage: "arrow.left") { follow(current, proxy) }
                    .frame(maxWidth: .infinity).padding(.bottom, 24)
                    .focusSection()
                    .transition(.opacity)
                }
            }
            .animation(.smooth, value: follows)
            .task {
                guard let current else { return }
                proxy.scrollTo(current, anchor: Self.restingPlace)
                // The line has to be on screen before it can take focus.
                await Task.yield()
                focused = current
            }
            .onChange(of: matches) {
                if let first = matches?.min() {
                    proxy.scrollTo(first, anchor: .top)
                } else if let found {
                    proxy.scrollTo(found, anchor: Self.restingPlace)
                    follow(found, proxy)
                }
            }
            .onChange(of: current) { old, new in
                guard follows, matches == nil, let new else { return }
                if focused != nil, focused == old { focused = new }
                glide(to: new, proxy)
            }
            // Moving to a line that isn't the spoken one is reading on one's own.
            .onChange(of: focused) { _, line in
                // Nor is the one chosen from a search, which the video is still on its way to.
                guard let line, line != found else { return }
                found = nil
                if line != transcript.paragraphIndex(at: control.time) { follows = false }
            }
        }
        .onChange(of: query) { findMatches(in: transcript) }
        .onChange(of: translation?.done) { findMatches(in: transcript) }
        .task { if model.skipsSponsors { sponsors = await TVModel.sponsorTimes(of: video.id) } }
    }

    private func follow(_ line: Int, _ proxy: ScrollViewProxy) {
        follows = true
        glide(to: line, proxy)
        Task {
            // The line has to be on screen before it can take focus.
            await Task.yield()
            focused = line
        }
    }

    private func glide(to line: Int, _ proxy: ScrollViewProxy) {
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.5)) { proxy.scrollTo(line, anchor: Self.restingPlace) }
    }

    private func row(_ paragraph: TranscriptParagraph, current: Int?, isWordTimed: Bool) -> some View {
        let skipped = control.plan.map { $0.step(at: paragraph.start) != .play } ?? false
        let place: TVTranscriptRow.Place = current.map { paragraph.id == $0 ? .spoken : paragraph.id < $0 ? .said : .coming } ?? .coming
        return Button {
            control.seek(to: paragraph.start)
            if matches == nil {
                follows = true
            } else {
                // Found: the whole transcript again, at that line.
                found = paragraph.id
                query = ""
                matches = nil
            }
        } label: {
            TVTranscriptRow(paragraph: paragraph, place: place, isWordTimed: isWordTimed, control: control)
                .opacity(skipped ? 0.45 : 1)
        }
        .buttonStyle(TVTranscriptRowStyle())
        .contextMenu {
            Button("Save Moment", systemImage: "bookmark") { keep(paragraph) }
        }
        .focused($focused, equals: paragraph.id)
        .id(paragraph.id)
        .accessibilityAddTraits(place == .spoken ? .isSelected : [])
    }

    // MARK: Header

    private var skimPlan: SkimPlan? {
        guard let points = model.digests[video.id]?.points, !points.isEmpty else { return nil }
        let length = control.duration > 0 ? control.duration : (video.duration ?? 0)
        guard length > 0 else { return nil }
        let plan = SkimPlan(points: points.map(\.start), duration: length, skipping: sponsors)
        return plan.isEmpty ? nil : plan
    }

    private func header(_ transcript: Transcript, original: Transcript, current: Int?) -> some View {
        let paragraph = current.flatMap { transcript.paragraphs.indices.contains($0) ? transcript.paragraphs[$0] : nil }
        let done = paragraph.map { saved == $0.start } ?? false
        return VStack(alignment: .leading, spacing: 16) {
            Text("Transcript").font(.tv(.headline, bold: true))
            HStack(spacing: 20) {
                Button(done ? "Saved" : "Save Moment", systemImage: done ? "checkmark" : "bookmark") {
                    if let paragraph { keep(paragraph) }
                }
                .disabled(paragraph == nil || done)
                if control.isSkimming {
                    Button("Stop Skim", systemImage: "bolt.slash") { control.stopSkim() }
                } else if let plan = skimPlan {
                    Button("Skim · \(max(1, Int((plan.total / 60).rounded()))) min", systemImage: "bolt") { control.startSkim(plan) }
                }
            }
            .font(.tv(.caption))
            HStack(spacing: 20) {
                TextField("Search", text: $query).focused($isSearchFocused)
                if !query.isEmpty { Button("Clear", systemImage: "xmark") { query = "" }.labelStyle(.iconOnly) }
                languages(original, current: current)
            }
            .font(.tv(.caption))
            if let translation, translation.done < translation.total {
                Text("Translating… \(translation.done * 100 / translation.total)%").font(.tv(.caption)).monospacedDigit().foregroundStyle(.secondary)
            } else if let notice {
                Text(notice).font(.tv(.caption)).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 44).padding(.top, 36)
        .frame(maxWidth: .infinity, alignment: .leading)
        .focusSection()
    }

    private func findMatches(in transcript: Transcript) {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        matches = needle.isEmpty ? nil : Set(transcript.paragraphs.filter { $0.text.localizedStandardContains(needle) }.map(\.id))
    }

    // MARK: Languages

    private var listenerLanguage: Locale.Language { Locale.preferredLanguages.first.map(Locale.Language.init(identifier:)) ?? Locale.current.language }

    @ViewBuilder private func languages(_ original: Transcript, current: Int?) -> some View {
        let target = listenerLanguage, code = target.languageCode?.identifier ?? "en"
        let isForeign = Locale.Language(identifier: original.track.languageCode).languageCode != target.languageCode
        if tracks.count > 1 || (isForeign && model.activeProvider != nil) {
            Menu("Language", systemImage: "translate") {
                if isForeign, let provider = model.activeProvider {
                    let name = Locale.current.localizedString(forLanguageCode: code) ?? code
                    Toggle("Translate to \(name) with \(provider.title)", isOn: Binding(get: { translation != nil }, set: { on in
                        if on { translate(original, from: current ?? 0, into: target) } else { stopTranslating() }
                    }))
                }
                Picker("Captions", selection: Binding(get: { original.track.id }, set: { id in
                    if let track = tracks.first(where: { $0.id == id }) { read(track, instead: original) }
                })) {
                    ForEach(tracks) { Text($0.name).tag($0.id) }
                }
            }
            .labelStyle(.iconOnly)
        }
    }

    private func read(_ track: CaptionTrack, instead original: Transcript) {
        guard track != original.track else { return }
        stopTranslating()
        Task {
            do {
                let transcript = try await model.transcript(of: track)
                follows = true
                query = ""
                matches = nil
                phase = .ready(transcript)
            } catch {
                notice = "Those captions couldn't be read."
            }
        }
    }

    private func translate(_ original: Transcript, from current: Int, into language: Locale.Language) {
        stopTranslating()
        let batches = original.translationBatches(from: current)
        guard !batches.isEmpty else { return }
        translation = Translation(total: batches.count)
        translating = Task {
            do {
                let reader = try model.makeReader()
                for batch in batches {
                    let texts = try await reader.translate(batch, into: language)
                    try Task.checkCancellation()
                    guard var held = translation else { return }
                    held.texts.merge(texts) { $1 }
                    held.transcript = original.translated(with: held.texts)
                    held.done += 1
                    translation = held
                }
            } catch {
                guard !Task.isCancelled else { return }
                // What was translated stays; the rest reads as it was spoken.
                if translation?.texts.isEmpty == false { translation?.done = batches.count } else { translation = nil }
                notice = "The translation stopped: \(error.localizedDescription)"
            }
        }
    }

    private func stopTranslating() {
        translating?.cancel()
        translating = nil
        translation = nil
        notice = nil
    }

    private func keep(_ paragraph: TranscriptParagraph) {
        model.library.saveMoment(video, at: paragraph.start, quote: paragraph.text)
        model.touch()
        saved = paragraph.start
    }

    private func load() async {
        phase = .loading
        do {
            phase = try await model.liveTranscript(of: video).map(Phase.ready) ?? .noCaptions
            tracks = (try? await model.stream(for: video.id).captionTracks) ?? []
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }
}

/// One passage. Only the spoken one follows the player's clock.
private struct TVTranscriptRow: View {
    enum Place { case said, spoken, coming }

    let paragraph: TranscriptParagraph
    let place: Place
    let isWordTimed: Bool
    let control: TVPlayerControl
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isFocused) private var focused

    private static let font = Font.custom("BearSansUI-Bold", fixedSize: 31)

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(clock(paragraph.start)).font(.custom("BearSansUI-Regular", fixedSize: 22).monospacedDigit()).foregroundStyle(.secondary)
            if isWordTimed {
                // The same layout resting or spoken, so the lines don't break differently as it lights.
                if place == .spoken {
                    TimelineView(.animation(paused: !control.isPlaying)) { _ in
                        let time = control.now
                        WordFlow(spacing: 8) {
                            ForEach(Array(paragraph.timedWords.enumerated()), id: \.offset) { _, word in
                                KaraokeWord(word: word, time: time, font: Self.font, lift: reduceMotion ? 0 : 3, swells: false)
                            }
                        }
                    }
                } else {
                    WordFlow(spacing: 8) {
                        ForEach(Array(paragraph.words.enumerated()), id: \.offset) { _, word in
                            Text(word.text).font(Self.font).fixedSize()
                        }
                    }
                    .foregroundStyle(Color.primary.opacity(dimming))
                }
            } else {
                Text(paragraph.text).font(Self.font)
                    .multilineTextAlignment(.leading)
                    .foregroundStyle(Color.primary.opacity(place == .spoken ? 1 : dimming))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.smooth, value: place)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(clock(paragraph.start)), \(paragraph.text)")
    }

    /// The focused line is on its light card, where dimmed text would be hard to read.
    private var dimming: Double { focused ? 0.9 : place == .said ? 0.6 : 0.38 }
}

/// The focused line lifts onto a light card, its text turning dark.
private struct TVTranscriptRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Card(configuration: configuration) }

    private struct Card: View {
        let configuration: Configuration
        @Environment(\.isFocused) private var focused
        @Environment(TVModel.self) private var model

        var body: some View {
            configuration.label
                .padding(.horizontal, 20).padding(.vertical, 14)
                .environment(\.colorScheme, focused ? .light : .dark)
                .background(focused ? model.accent.color : .clear, in: .rect(cornerRadius: 20))
                .scaleEffect(configuration.isPressed ? 0.98 : focused ? 1.03 : 1)
                .animation(.smooth(duration: 0.2), value: focused)
        }
    }
}

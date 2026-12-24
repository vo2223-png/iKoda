import KodaCore
import SwiftUI

/// The transcript on a glass sheet over the video, read along with it as on the iPhone: the passage
/// being spoken is bright and fills word by word when YouTube times every word, what was said is
/// grey and what's to come dimmer. It follows the video until the remote moves off the spoken line;
/// Follow Along brings it back. Selecting a line plays from there.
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
    /// The time of the moment just saved, so the button can say so.
    @State private var saved: TimeInterval?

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
    }

    @ViewBuilder private var content: some View {
        switch phase {
        case .loading: TVStatus(message: nil).task { await load() }
        case .noCaptions: TVStatus(message: "This video has no captions to read.")
        case .failed(let message): TVStatus(message: message) { Task { await load() } }
        case .ready(let transcript): ready(transcript)
        }
    }

    private func ready(_ transcript: Transcript) -> some View {
        let current = transcript.paragraphIndex(at: control.time)
        return ScrollViewReader { proxy in
            VStack(alignment: .leading, spacing: 0) {
                header(transcript, current: current)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(transcript.paragraphs) { paragraph in
                            row(paragraph, current: current, isWordTimed: transcript.isWordTimed)
                        }
                    }
                    .padding(.horizontal, 24).padding(.vertical, 40)
                }
                .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.07),
                                             .init(color: .black, location: 0.92), .init(color: .clear, location: 1)],
                                     startPoint: .top, endPoint: .bottom))
                .focusSection()
                // The button below is past every line still to come, so Left brings the video's line back.
                .onMoveCommand { direction in
                    if direction == .left, !follows, let current { follow(current, proxy) }
                }
                if !follows, let current {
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
            .onChange(of: current) { old, new in
                guard follows, let new else { return }
                if focused != nil, focused == old { focused = new }
                glide(to: new, proxy)
            }
            // Moving to a line that isn't the spoken one is reading on one's own.
            .onChange(of: focused) { _, line in
                if let line, line != transcript.paragraphIndex(at: control.time) { follows = false }
            }
        }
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
            follows = true
            control.seek(to: paragraph.start)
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

    private func header(_ transcript: Transcript, current: Int?) -> some View {
        let paragraph = current.flatMap { transcript.paragraphs.indices.contains($0) ? transcript.paragraphs[$0] : nil }
        let done = paragraph.map { saved == $0.start } ?? false
        return VStack(alignment: .leading, spacing: 16) {
            Text("Transcript").font(.headline)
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
            .font(.caption)
        }
        .padding(.horizontal, 44).padding(.top, 36)
        .frame(maxWidth: .infinity, alignment: .leading)
        .focusSection()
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

    private static let font = Font.system(size: 31, weight: .semibold)

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(clock(paragraph.start)).font(.system(size: 22).monospacedDigit()).foregroundStyle(.secondary)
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

    private var dimming: Double { place == .said ? 0.6 : 0.38 }
}

/// The focused line lifts onto a light card, its text turning dark.
private struct TVTranscriptRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Card(configuration: configuration) }

    private struct Card: View {
        let configuration: Configuration
        @Environment(\.isFocused) private var focused

        var body: some View {
            configuration.label
                .padding(.horizontal, 20).padding(.vertical, 14)
                .environment(\.colorScheme, focused ? .light : .dark)
                .background(focused ? TVTheme.lace : .clear, in: .rect(cornerRadius: 20))
                .scaleEffect(configuration.isPressed ? 0.98 : focused ? 1.03 : 1)
                .animation(.smooth(duration: 0.2), value: focused)
        }
    }
}

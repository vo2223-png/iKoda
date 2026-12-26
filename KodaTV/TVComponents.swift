import KodaCore
import SwiftUI

enum TVTheme {
    static let cardWidth: CGFloat = 400
}

/// "5:07" or "1:05:07".
func clock(_ seconds: TimeInterval) -> String {
    let total = max(0, Int(seconds))
    let (h, m, s) = (total / 3600, total % 3600 / 60, total % 60)
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
}

/// A video's picture with its length and, when it was watched here, how far it got.
struct TVThumbnail: View {
    let video: Video
    var fraction: Double?
    var summary: Summary?

    /// Where a video stands with its summary, shown in the picture's corner.
    enum Summary { case writing, kept }

    var body: some View {
        Color.clear
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                AsyncImage(url: video.thumbnailURL) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFill()
                    case .failure:
                        AsyncImage(url: video.fallbackThumbnailURL) { $0.resizable().scaledToFill() } placeholder: { Color.white.opacity(0.08) }
                    default:
                        Color.white.opacity(0.08)
                    }
                }
            }
            .clipShape(.rect(cornerRadius: 12, style: .continuous))
            .overlay(alignment: .bottomTrailing) {
                if let duration = video.duration, !video.isLive {
                    Text(clock(duration))
                        .font(.tv(.caption2)).fontWeight(.medium)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(.black.opacity(0.65), in: .rect(cornerRadius: 5))
                        .padding(8)
                }
            }
            .overlay(alignment: .topLeading) {
                if let summary {
                    Group {
                        switch summary {
                        case .writing: ProgressView().controlSize(.small)
                        case .kept: Image(systemName: "sparkles").font(.tv(.caption)).fontWeight(.semibold)
                        }
                    }
                    .frame(width: 34, height: 34)
                    .background(.black.opacity(0.65), in: .circle)
                    .padding(8)
                }
            }
            .overlay(alignment: .bottom) {
                if let fraction {
                    GeometryReader { proxy in
                        Rectangle().fill(.white.opacity(0.25))
                            .overlay(alignment: .leading) { Rectangle().fill(Color(red: 0.88, green: 0.35, blue: 0.27)).frame(width: proxy.size.width * fraction) }
                    }
                    .frame(height: 5)
                }
            }
            .accessibilityHidden(true)
    }
}

extension EnvironmentValues {
    /// Set where the focused video fills the screen: cards are then only their picture, and tell which one has the focus.
    @Entry var tvSpotlight: ((Video) -> Void)? = nil
}

/// A video as a card the remote can focus; selecting it plays the video, and holding Select (or
/// pressing Play/Pause) opens its page.
struct TVVideoCard: View {
    let video: Video
    var caption: String?
    /// Set while a playlist is being edited: selecting the card takes the video out instead of playing it.
    var remove: (() -> Void)?
    var removeSymbol = "minus.circle.fill"
    @Environment(TVModel.self) private var model
    /// When a hold last opened the page.
    @State private var heldAt = Date.distantPast
    @Environment(\.tvSpotlight) private var spotlight
    @FocusState private var isFocused: Bool

    var body: some View {
        Button {
            // A hold ends in a release, which the button also takes for a press: once the page is
            // open for it, that must not play the video too.
            guard Date.now.timeIntervalSince(heldAt) > 1.5 else { return }
            if let remove { return remove() }
            model.playRequest = TVPlayRequest(video: video, start: model.resumePoint(of: video) ?? 0)
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                TVThumbnail(video: video, fraction: model.fraction(of: video), summary: summaryState)
                    // Its own height: in a row as high as its first card, the picture would shrink to fit.
                    .frame(height: TVTheme.cardWidth * 9 / 16)
                    .overlay(alignment: .topTrailing) {
                        if remove != nil {
                            Image(systemName: removeSymbol)
                                .font(.tv(.title3)).symbolRenderingMode(.palette).foregroundStyle(.white, removeSymbol == "minus.circle.fill" ? .red : .gray)
                                .padding(10)
                                .accessibilityHidden(true)
                        }
                    }
                if spotlight == nil { VStack(alignment: .leading, spacing: 6) {
                    // A space keeps the lines of a text that isn't known, so every card is as high.
                    Text(video.title.isEmpty ? " " : video.title)
                        .font(.tv(.callout)).fontWeight(.medium)
                        .lineLimit(2, reservesSpace: true)
                        .multilineTextAlignment(.leading)
                    let line = caption ?? video.byline
                    Text(line.isEmpty ? " " : line)
                        .font(.tv(.caption)).foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 16).padding(.bottom, 16) }
            }
            .frame(width: TVTheme.cardWidth, alignment: .leading)
        }
        .buttonStyle(.card)
        .focused($isFocused)
        .onChange(of: isFocused) { if isFocused { spotlight?(video) } }
        .accessibilityLabel([video.title, video.byline].filter { !$0.isEmpty }.joined(separator: ", "))
        // Holding Select, or pressing Play/Pause, opens the video's page: Resume or Play, the summary,
        // the transcript, comments. The button takes Select for itself, so its own long-press
        // modifier never fired; a gesture alongside it does.
        .simultaneousGesture(LongPressGesture(minimumDuration: 0.6).onEnded { _ in
            heldAt = .now
            model.pageVideo = video
        })
        .onPlayPauseCommand { model.pageVideo = video }
    }

    private var summaryState: TVThumbnail.Summary? {
        if model.summarizing.contains(video.id) { .writing } else if model.digests[video.id] != nil { .kept } else { nil }
    }
}

/// A titled row of cards that scrolls sideways.
struct TVShelfRow: View {
    let title: String
    let videos: [Video]
    var captions: [String: String] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(title).font(.tv(.title3)).fontWeight(.semibold).lineLimit(1).padding(.leading, 8)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 40) {
                    ForEach(videos) { TVVideoCard(video: $0, caption: captions[$0.id]) }
                }
                .padding(.vertical, 30).padding(.horizontal, 8)
            }
            .scrollClipDisabled()
            // As wide as the page, so Down reaches a short row from anywhere above it.
            .focusSection()
        }
    }
}

extension View {
    /// Attaches dialogs and alerts that keep the system's own colours. They would take the app's cream
    /// tint, which can't be read on the white the system puts under the focused button.
    func tvDialogs(@ViewBuilder _ attach: (Color) -> some View) -> some View {
        background { attach(Color.clear).tint(nil) }
    }
}

/// What a screen shows while it loads, and when that fails.
struct TVStatus: View {
    let message: String?
    var retry: (() -> Void)?

    var body: some View {
        VStack(spacing: 24) {
            if let message {
                Text(message).font(.tv(.callout)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                if let retry { Button("Try Again", action: retry) }
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, minHeight: 400)
    }
}

/// A scrolling page whose title goes with it. The system's stays where it is on tvOS, with the content
/// passing underneath.
struct TVScrollPage<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.tv(.title2)).fontWeight(.bold)
                    .padding(.horizontal, 60).padding(.top, 20)
                    .accessibilityAddTraits(.isHeader)
                content.frame(maxWidth: .infinity)
            }
        }
    }
}

/// A page with nothing on it, or nothing left. Its button keeps the focus here: with nothing to focus it
/// would go to the tabs, where the remote's Back leaves the app.
struct TVEmptyPage: View {
    let message: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 32) {
            Text(message).font(.tv(.callout)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("Go Back") { dismiss() }
        }
        .frame(maxWidth: .infinity, minHeight: 400)
    }
}

/// A focused row lifts onto a light card, its text turning dark.
struct TVRowStyle: ButtonStyle {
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

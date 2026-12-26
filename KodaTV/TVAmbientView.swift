import KodaCore
import SwiftUI

/// The listener's own words, one at a time on the whole screen: moments they saved from transcripts and the
/// main points of videos they summarized, each over its video's picture, slowly changing. Select plays the
/// video from there; Left and Right move on; Menu leaves. It sets no idle timer, so the system's own
/// screen saver still takes over after the time the listener chose.
struct TVAmbientView: View {
    struct Item: Identifiable, Hashable {
        let id: String
        let video: Video
        let start: TimeInterval
        let text: String
        /// "Saved moment" or "Key point".
        let label: String
    }

    /// In a random order, chosen once, so the screen being rebuilt does not reshuffle it.
    @State private var items: [Item]
    @State private var index = 0
    @State private var playing: TVPlayRequest?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// How long each stays.
    private let interval: Duration = .seconds(14)

    init(items: [Item]) {
        _items = State(initialValue: items.shuffled())
    }

    private var item: Item { items[index] }

    var body: some View {
        Button { playing = TVPlayRequest(video: item.video, start: item.start) } label: {
            ZStack(alignment: .bottomLeading) {
                backdrop
                VStack(alignment: .leading, spacing: 28) {
                    Text(item.label.uppercased())
                        .font(.tv(.callout)).fontWeight(.semibold).tracking(2).foregroundStyle(.white.opacity(0.6))
                    Text("“\(item.text)”")
                        .font(.system(size: 56, weight: .medium, design: .serif))
                        .lineLimit(6).minimumScaleFactor(0.6)
                        .multilineTextAlignment(.leading)
                        .foregroundStyle(.white)
                    Text("\(item.video.title) · \(clock(item.start))")
                        .font(.tv(.callout)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                }
                .id(item.id)
                .transition(.opacity)
                .padding(.horizontal, 120).padding(.bottom, 110)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(.plain)
        .ignoresSafeArea()
        .onMoveCommand { direction in
            switch direction {
            case .left: step(-1)
            case .right: step(1)
            default: break
            }
        }
        .task(id: index) {
            // Whatever moves it on, the next waits the full time.
            try? await Task.sleep(for: interval)
            if !Task.isCancelled { step(1) }
        }
        .fullScreenCover(item: $playing) { TVPlayerScreen(request: $0) }
    }

    /// The video's picture, large, dimmed and blurred so the words stay readable over any of them.
    private var backdrop: some View {
        AsyncImage(url: item.video.thumbnailURL) { phase in
            if case .success(let image) = phase {
                image.resizable().scaledToFill()
            } else {
                Color.clear
            }
        }
        .id(item.id)
        .scaleEffect(reduceMotion ? 1.1 : 1.18)
        .blur(radius: 70)
        .overlay(LinearGradient(colors: [.black.opacity(0.35), .black.opacity(0.85)], startPoint: .top, endPoint: .bottom))
        .background(Color.black)
        .clipped()
        .transition(.opacity)
    }

    private func step(_ by: Int) {
        guard items.count > 1 else { return }
        withAnimation(.easeInOut(duration: 1.2)) {
            index = (index + by + items.count) % items.count
        }
    }
}

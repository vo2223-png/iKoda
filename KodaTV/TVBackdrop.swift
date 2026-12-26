import KodaCore
import SwiftUI

/// A video's picture as the page itself: large in the top trailing corner and faded into the theme's
/// colour towards the text.
struct TVBackdrop: View {
    let video: Video?

    var body: some View {
        Color.clear
            .frame(width: 1400, height: 788)
            .overlay {
                if let video {
                    AsyncImage(url: video.thumbnailURL, transaction: Transaction(animation: .smooth(duration: 0.4))) { phase in
                        switch phase {
                        case .success(let image): image.resizable().scaledToFill()
                        case .failure: AsyncImage(url: video.fallbackThumbnailURL) { $0.resizable().scaledToFill() } placeholder: { Color.clear }
                        default: Color.clear
                        }
                    }
                    .id(video.id)
                    .transition(.opacity)
                }
            }
            .clipped()
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black.opacity(0.35), location: 0.35),
                                         .init(color: .black, location: 0.72)], startPoint: .leading, endPoint: .trailing))
            .mask(LinearGradient(stops: [.init(color: .black, location: 0.5), .init(color: .clear, location: 1)],
                                 startPoint: .top, endPoint: .bottom))
            .animation(.smooth(duration: 0.4), value: video?.id)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

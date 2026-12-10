import KodaCore
import SwiftUI

/// A faint wash of the thumbnail's colours behind the top of the watch page, fading into the page
/// colour before the related videos. It is meant to be felt, not seen: it holds still (the video is
/// what moves), skips grey pictures, and steps aside for Increase Contrast or when switched off.
struct AmbientWash: View {
    let video: Video
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var palette = PaletteModel()

    private var shows: Bool {
        app.settings.ambientWatchColor && contrast == .standard && !palette.palette.isMuted
    }

    var body: some View {
        MeshGradient(width: 3, height: 3, points: [
            [0, 0], [0.5, 0], [1, 0],
            [0, 0.5], [0.5, 0.5], [1, 0.5],
            [0, 1], [0.5, 1], [1, 1],
        ], colors: palette.palette.mesh)
        .mask {
            LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black.opacity(0.6), location: 0.3),
                                   .init(color: .clear, location: 0.72)], startPoint: .top, endPoint: .bottom)
        }
        .opacity(shows ? (colorScheme == .dark ? 0.3 : 0.15) : 0)
        .animation(.easeInOut(duration: 0.5), value: shows)
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: video.id) {
            guard app.settings.ambientWatchColor else { return }
            await palette.load(video.thumbnail ?? Artwork(url: video.thumbnailURL, width: 16, height: 9))
        }
    }
}

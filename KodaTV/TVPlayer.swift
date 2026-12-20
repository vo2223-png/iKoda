import AVKit
import KodaCore
import SwiftUI

/// Where to start which video.
struct TVPlayRequest: Identifiable {
    let id = UUID()
    let video: Video
    var start: TimeInterval = 0
}

/// A video on the whole screen: the system's player and remote controls, over the stream.
struct TVPlayerScreen: View {
    let request: TVPlayRequest
    @Environment(TVModel.self) private var model
    @State private var stream: VideoStream?
    @State private var chapters: [VideoChapter] = []
    @State private var failure: String?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let stream {
                TVPlayerView(stream: stream, video: request.video, start: request.start, chapters: chapters) { position, duration in
                    model.library.setProgress(position, of: duration, for: request.video.id)
                }
                .ignoresSafeArea()
            } else if let failure {
                TVStatus(message: failure)
            } else {
                ProgressView()
            }
        }
        .task {
            do {
                stream = try await model.stream(for: request.video.id)
                model.library.recordWatch(request.video)
            } catch {
                failure = error.localizedDescription
            }
        }
        // The chapters come once the video is playing, so they never hold it up.
        .task(id: stream != nil) {
            guard stream != nil else { return }
            chapters = (try? await model.music.watchPage(request.video.id).chapters) ?? []
        }
    }
}

private struct TVPlayerView: UIViewControllerRepresentable {
    let stream: VideoStream
    let video: Video
    let start: TimeInterval
    let chapters: [VideoChapter]
    let onProgress: (TimeInterval, TimeInterval) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onProgress: onProgress) }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let item = AVPlayerItem(url: stream.url)
        let title = AVMutableMetadataItem()
        title.identifier = .commonIdentifierTitle
        title.value = video.title as NSString
        title.extendedLanguageTag = "und"
        item.externalMetadata = [title]
        let player = AVPlayer(playerItem: item)
        let controller = AVPlayerViewController()
        controller.player = player
        context.coordinator.attach(player, start: start)
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        context.coordinator.show(chapters, videoDuration: video.duration)
    }

    static func dismantleUIViewController(_ controller: AVPlayerViewController, coordinator: Coordinator) {
        coordinator.stop()
    }

    @MainActor
    final class Coordinator {
        private let onProgress: (TimeInterval, TimeInterval) -> Void
        private var player: AVPlayer?
        private var observer: Any?
        private var shownChapters: [VideoChapter] = []

        init(onProgress: @escaping (TimeInterval, TimeInterval) -> Void) {
            self.onProgress = onProgress
        }

        func attach(_ player: AVPlayer, start: TimeInterval) {
            self.player = player
            observer = player.addPeriodicTimeInterval(every: 10) { [weak self] in self?.report() }
            if start > 1 {
                player.seek(to: CMTime(seconds: start, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { _ in
                    player.play()
                }
            } else {
                player.play()
            }
        }

        /// Puts the chapters on the player's own bar, where the remote can step between them by name.
        func show(_ chapters: [VideoChapter], videoDuration: TimeInterval?) {
            guard chapters.count >= 2, chapters != shownChapters, let item = player?.currentItem else { return }
            shownChapters = chapters
            let known = item.duration.seconds
            let total = known.isFinite && known > 0 ? known : (videoDuration ?? chapters[chapters.count - 1].start + 60)
            let groups = chapters.indices.map { index -> AVTimedMetadataGroup in
                let title = AVMutableMetadataItem()
                title.identifier = .commonIdentifierTitle
                title.value = chapters[index].title as NSString
                title.extendedLanguageTag = "und"
                let start = CMTime(seconds: chapters[index].start, preferredTimescale: 600)
                let end = CMTime(seconds: max(chapters[index].start + 1, index + 1 < chapters.count ? chapters[index + 1].start : total), preferredTimescale: 600)
                return AVTimedMetadataGroup(items: [title], timeRange: CMTimeRange(start: start, end: end))
            }
            item.navigationMarkerGroups = [AVNavigationMarkersGroup(title: nil, timedNavigationMarkers: groups)]
        }

        func report() {
            guard let player, let duration = player.currentItem?.duration.seconds, duration.isFinite, duration > 0 else { return }
            onProgress(player.currentTime().seconds, duration)
        }

        func stop() {
            report()
            player?.pause()
            if let observer { player?.removeTimeObserver(observer) }
            observer = nil
            player = nil
        }
    }
}

private extension AVPlayer {
    /// Calls `action` on the main actor every `seconds` of playback.
    func addPeriodicTimeInterval(every seconds: TimeInterval, _ action: @escaping @MainActor () -> Void) -> Any {
        addPeriodicTimeObserver(forInterval: CMTime(seconds: seconds, preferredTimescale: 1), queue: .main) { _ in
            MainActor.assumeIsolated { action() }
        }
    }
}

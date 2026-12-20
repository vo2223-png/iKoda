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
    @State private var failure: String?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let stream {
                TVPlayerView(stream: stream, video: request.video, start: request.start) { position, duration in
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
    }
}

private struct TVPlayerView: UIViewControllerRepresentable {
    let stream: VideoStream
    let video: Video
    let start: TimeInterval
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

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {}

    static func dismantleUIViewController(_ controller: AVPlayerViewController, coordinator: Coordinator) {
        coordinator.stop()
    }

    @MainActor
    final class Coordinator {
        private let onProgress: (TimeInterval, TimeInterval) -> Void
        private var player: AVPlayer?
        private var observer: Any?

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

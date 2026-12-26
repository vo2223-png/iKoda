import AVKit
import KodaCore
import SwiftUI

/// Where to start which video, and the videos to play after it, one by one, from a playlist.
struct TVPlayRequest: Identifiable {
    let id = UUID()
    let video: Video
    var start: TimeInterval = 0
    var queue: [Video] = []

    /// The playlist from its first video on.
    init(playlist videos: [Video]) {
        video = videos[0]
        queue = Array(videos.dropFirst())
    }

    init(video: Video, start: TimeInterval = 0) {
        self.video = video
        self.start = start
    }
}

/// A video on the whole screen: the system's player and remote controls, over the stream.
struct TVPlayerScreen: View {
    @Environment(TVModel.self) private var model
    /// What is playing now: a queue moves it on to the next video when one ends.
    @State private var current: TVPlayRequest
    @State private var stream: VideoStream?
    @State private var chapters: [VideoChapter] = []
    /// The page's channel, for a video whose card didn't say or had no id to open.
    @State private var pageChannel: ChannelRef?
    /// Both channels of a collaboration.
    @State private var collaborators: [ChannelRef] = []
    @State private var failure: String?
    /// The YouTube app was asked for and isn't there.
    @State private var youTubeMissing = false
    @Environment(\.openURL) private var openURL
    /// What YouTube would play next, for when nothing is queued.
    @State private var suggested: Video?
    /// What the Info panel sees of the player; a new one for each video.
    @State private var control = TVPlayerControl()
    /// What the listener's other devices are offered to take up.
    @State private var handoff = TVHandoff()

    init(request: TVPlayRequest) {
        _current = State(initialValue: request)
    }

    /// Why a video won't play, in words; YouTube's own when it gave any.
    private static func message(for error: Error) -> String {
        switch error as? MusicError {
        case .unplayable(let reason): reason ?? "This video isn't available."
        case .network: "Couldn't connect. Check your connection and try again."
        case .botCheck, .rateLimited: "YouTube is refusing this request right now. Try again in a little while."
        default: "This video couldn't be played."
        }
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let stream {
                TVPlayerView(stream: stream, video: current.video, start: current.start, chapters: chapters, channels: channels, model: model, control: control, speed: model.playbackSpeed, isKeptOut: model.isKeptOut(current.video), onToggleHistory: {
                    let keeps = !model.isKeptOut(current.video)
                    model.setKeptOut(keeps, current.video)
                    if keeps { handoff.end() }
                }, onProgress: { position, duration in
                    // Kept out: nothing is saved here, or offered to the other devices.
                    guard !model.isKeptOut(current.video) else { return }
                    model.recordProgress(current.video, position: position, duration: duration)
                    model.touch()
                    handoff.offer(current.video.id, at: position)
                }, onFinish: finished, onNext: { play($0, then: []) })
                .id(current.id)
                .ignoresSafeArea()
            } else if let failure {
                refused(failure)
            } else {
                ProgressView()
            }
        }
        .onDisappear {
            handoff.end()
            if model.nowPlaying?.control === control { model.nowPlaying = nil }
        }
        .onChange(of: model.skipsToNext) {
            if let next = model.takeQueued() { play(next, then: current.queue) }
        }
        .task(id: current.id) {
            model.nowPlaying = (current.video, control)
            do {
                stream = try await model.stream(for: current.video.id)
                await model.startedWatching(current.video)
            } catch {
                failure = Self.message(for: error)
            }
        }
        .task(id: current.id) {
            guard model.jumpsOverSponsors else { return }
            // The control of this video: a queue may have moved on by the time the answer comes.
            let control = control
            control.skips = SponsorSkips(await SponsorBlock.segments(for: current.video.id))
        }
        // The chapters come once the video is playing, so they never hold it up.
        .task(id: stream != nil) {
            guard stream != nil else { return }
            collaborators = []
            guard let page = try? await model.music.watchPage(current.video.id), !Task.isCancelled else { return }
            chapters = page.chapters
            pageChannel = page.video.channel
            collaborators = page.collaborators
            let offered = model.library.offerable(page.related.videos)
            suggested = offered.first { $0.id == page.autoplayId } ?? offered.first
        }
    }

    /// The video's channel, or both of a collaboration.
    private var channels: [ChannelRef] {
        if collaborators.count > 1 { return collaborators }
        let own = current.video.channel
        return [own?.id != nil ? own : pageChannel ?? own].compactMap { $0 }
    }

    /// The video ended: what an iPhone lined up starts at once, then the next of the playlist. With
    /// neither, what YouTube would play is
    /// returned, to be offered first, if Autoplay is on; otherwise the player stays.
    private func finished() -> Video? {
        if let next = model.takeQueued() {
            play(next, then: current.queue)
            return nil
        }
        if let next = current.queue.first {
            play(next, then: Array(current.queue.dropFirst()))
            return nil
        }
        return model.autoplaysVideos ? suggested : nil
    }

    /// A video that won't play: ask again, or hand it to Apple TV's YouTube app.
    private func refused(_ message: String) -> some View {
        VStack(spacing: 40) {
            Text(youTubeMissing ? "The YouTube app couldn't be opened. Install it from the App Store on this Apple TV." : message)
                .font(.tv(.callout)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            HStack(spacing: 40) {
                Button("Try Again", systemImage: "arrow.clockwise") {
                    play(current.video, then: current.queue, start: current.start)
                }
                Button("Open in YouTube", systemImage: "arrow.up.forward.app") {
                    guard let url = URL(string: "youtube://www.youtube.com/watch?v=\(current.video.id)") else { return }
                    openURL(url) { opened in youTubeMissing = !opened }
                }
            }
        }
        .padding(.horizontal, 120)
    }

    private func play(_ next: Video, then queue: [Video], start: TimeInterval = 0) {
        var request = TVPlayRequest(video: next, start: start)
        youTubeMissing = false
        request.queue = queue
        stream = nil
        chapters = []
        pageChannel = nil
        suggested = nil
        failure = nil
        control = TVPlayerControl()
        current = request
    }
}

private struct TVPlayerView: UIViewControllerRepresentable {
    let stream: VideoStream
    let video: Video
    let start: TimeInterval
    let chapters: [VideoChapter]
    let channels: [ChannelRef]
    let model: TVModel
    let control: TVPlayerControl
    let speed: Float
    let isKeptOut: Bool
    let onToggleHistory: () -> Void
    let onProgress: (TimeInterval, TimeInterval) -> Void
    /// The video to offer next, if any.
    let onFinish: () -> Video?
    let onNext: (Video) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(control: control, onProgress: onProgress, onFinish: onFinish, onNext: onNext) }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let item = AVPlayerItem(url: stream.url)
        let title = AVMutableMetadataItem()
        title.identifier = .commonIdentifierTitle
        title.value = video.title as NSString
        title.extendedLanguageTag = "und"
        item.externalMetadata = [title]
        let player = AVPlayer(playerItem: item)
        player.defaultRate = speed
        let controller = AVPlayerViewController()
        controller.player = player
        controller.customInfoViewControllers = TVPlayerInfo.panels(video: video, model: model, control: control)
        context.coordinator.attach(player, start: start)
        context.coordinator.controller = controller
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        context.coordinator.show(chapters, videoDuration: video.duration)
        context.coordinator.name(channels.map(\.name).formatted(.list(type: .and)))
        // A switch on the player's own bar, beside its audio and subtitle buttons.
        let keep = UIAction(title: isKeptOut ? "Not in History" : "Keep Out of History",
                            image: UIImage(systemName: isKeptOut ? "eye.slash.fill" : "eye"),
                            state: isKeptOut ? .on : .off) { [onToggleHistory] _ in onToggleHistory() }
        let coordinator = context.coordinator
        let transcript = UIAction(title: "Transcript", image: UIImage(systemName: "text.quote")) { [weak coordinator, model, video, control] _ in
            coordinator?.present(TVTranscriptSheet(video: video, control: control).environment(model))
        }
        // The system's own speed control doesn't appear on this bar, so the speeds are a menu of ours.
        let speeds = UIMenu(title: "Playback Speed", image: UIImage(systemName: "gauge.with.dots.needle.67percent"), options: .singleSelection,
                            children: Self.speeds.map { value in
            UIAction(title: value == 1 ? "Normal" : "\(value.formatted())×", state: value == speed ? .on : .off) { [model, control] _ in
                model.playbackSpeed = value
                control.setSpeed(value)
            }
        })
        let save = UIAction(title: "Save Moment", image: UIImage(systemName: "bookmark")) { [weak coordinator, model, video] _ in
            coordinator?.saveMoment(of: video, in: model)
        }
        // Only a channel with an id has a page to go to.
        // The bar draws every button's image in one colour, so these are symbols, not the avatars.
        let linked = channels.filter { $0.id != nil }
        func visit(_ channel: ChannelRef, title: String, image: UIImage?) -> UIAction {
            UIAction(title: title, image: image) { [model] _ in
                guard let id = channel.id else { return }
                model.channelAfterPlayer = .channel(channel, id: id)
                model.playRequest = nil
            }
        }
        // One channel is a button; a collaboration is a menu of its channels.
        let channelItem: UIMenuElement? = if linked.count > 1 {
            UIMenu(title: "Channels", image: UIImage(systemName: "person.2"),
                   children: linked.map { visit($0, title: $0.name, image: UIImage(systemName: "person.crop.circle")) })
        } else {
            linked.first.map { visit($0, title: "Go to Channel", image: UIImage(systemName: "person.crop.circle")) }
        }
        controller.transportBarCustomMenuItems = [channelItem, transcript, save, speeds, keep].compactMap { $0 }
    }

    private static let speeds: [Float] = [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2]

    static func dismantleUIViewController(_ controller: AVPlayerViewController, coordinator: Coordinator) {
        coordinator.stop()
    }

    @MainActor
    final class Coordinator {
        private let control: TVPlayerControl
        private let onProgress: (TimeInterval, TimeInterval) -> Void
        private let onFinish: () -> Video?
        private let onNext: (Video) -> Void
        private var player: AVPlayer?
        private var observer: Any?
        private var clock: Any?
        private var ended: Any?
        private var shownChapters: [VideoChapter] = []
        private var chapterPictures: Task<Void, Never>?
        private var wayBack: Task<Void, Never>?
        private var captioned: VideoChapter?
        private var channelName: String?
        weak var controller: AVPlayerViewController?

        init(control: TVPlayerControl, onProgress: @escaping (TimeInterval, TimeInterval) -> Void, onFinish: @escaping () -> Video?, onNext: @escaping (Video) -> Void) {
            self.control = control
            self.onProgress = onProgress
            self.onFinish = onFinish
            self.onNext = onNext
        }

        func attach(_ player: AVPlayer, start: TimeInterval) {
            self.player = player
            control.attach(player)
            control.onSkip = { [weak self] in self?.offerWayBack(to: $0) }
            observer = player.addPeriodicTimeInterval(every: 10) { [weak self] in self?.report() }
            // The Info panel follows the video, and Skim jumps over the gaps, off this clock.
            clock = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] time in
                MainActor.assumeIsolated {
                    guard let self, let item = self.player?.currentItem else { return }
                    self.control.tick(time.seconds, duration: item.duration.seconds)
                    self.caption(at: time.seconds, on: item)
                }
            }
            ended = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: player.currentItem, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.report()
                    if let next = self?.onFinish() { self?.offer(next) }
                }
            }
            if start > 1 {
                player.seek(to: CMTime(seconds: start, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { _ in
                    player.play()
                }
            } else {
                player.play()
            }
        }

        func name(_ channel: String?) {
            guard channel != channelName else { return }
            channelName = channel
            if let item = player?.currentItem { showCaption(on: item) }
        }

        /// The channel and the chapter being played, in the small line by the title.
        private func showCaption(on item: AVPlayerItem) {
            var parts = [channelName].compactMap { $0?.isEmpty == false ? $0 : nil }
            if let captioned, let index = shownChapters.firstIndex(of: captioned) {
                parts.append("Chapter \(index + 1) of \(shownChapters.count) · \(captioned.title)")
            }
            let line = AVMutableMetadataItem()
            line.identifier = .iTunesMetadataTrackSubTitle
            line.value = parts.joined(separator: " · ") as NSString
            line.extendedLanguageTag = "und"
            item.externalMetadata = item.externalMetadata.filter { $0.identifier != .iTunesMetadataTrackSubTitle } + (parts.isEmpty ? [] : [line])
        }

        private func caption(at seconds: TimeInterval, on item: AVPlayerItem) {
            guard let chapter = VideoChapter.current(in: shownChapters, at: seconds), chapter != captioned else { return }
            captioned = chapter
            showCaption(on: item)
        }

        /// Keeps the passage being spoken, or where the video is when it has no captions.
        func saveMoment(of video: Video, in model: TVModel) {
            let time = control.now
            Task { [weak self] in
                let transcript = try? await model.liveTranscript(of: video)
                let paragraph = transcript.flatMap { text in text.paragraphIndex(at: time).map { text.paragraphs[$0] } }
                model.library.saveMoment(video, at: paragraph?.start ?? time, quote: paragraph?.text ?? self?.captioned?.title ?? video.title)
                model.touch()
                self?.confirmSaved()
            }
        }

        private func confirmSaved() {
            wayBack?.cancel()
            controller?.contextualActions = [UIAction(title: "Moment Saved", image: UIImage(systemName: "checkmark")) { _ in }]
            wayBack = Task { [weak self] in
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled else { return }
                self?.controller?.contextualActions = []
            }
        }

        /// Puts the chapters on the player's own bar, where the remote can step between them by name.
        func show(_ chapters: [VideoChapter], videoDuration: TimeInterval?) {
            guard chapters.count >= 2, chapters != shownChapters, let item = player?.currentItem else { return }
            shownChapters = chapters
            let known = item.duration.seconds
            let total = known.isFinite && known > 0 ? known : (videoDuration ?? chapters[chapters.count - 1].start + 60)
            mark(chapters, total: total, pictures: [:], on: item)
            // The names are on the bar at once; the pictures follow when they have arrived.
            chapterPictures?.cancel()
            chapterPictures = Task { [weak self, weak item] in
                let pictures = await Self.pictures(for: chapters)
                guard !Task.isCancelled, !pictures.isEmpty, let item else { return }
                self?.mark(chapters, total: total, pictures: pictures, on: item)
            }
        }

        private func mark(_ chapters: [VideoChapter], total: TimeInterval, pictures: [Int: Data], on item: AVPlayerItem) {
            let groups = chapters.indices.map { index -> AVTimedMetadataGroup in
                let title = AVMutableMetadataItem()
                title.identifier = .commonIdentifierTitle
                title.value = chapters[index].title as NSString
                title.extendedLanguageTag = "und"
                let start = CMTime(seconds: chapters[index].start, preferredTimescale: 600)
                let end = CMTime(seconds: max(chapters[index].start + 1, index + 1 < chapters.count ? chapters[index + 1].start : total), preferredTimescale: 600)
                var items = [title]
                if let data = pictures[index] {
                    let picture = AVMutableMetadataItem()
                    picture.identifier = .commonIdentifierArtwork
                    picture.value = data as NSData
                    picture.dataType = kCMMetadataBaseDataType_JPEG as String
                    picture.extendedLanguageTag = "und"
                    items.append(picture)
                }
                return AVTimedMetadataGroup(items: items, timeRange: CMTimeRange(start: start, end: end))
            }
            item.navigationMarkerGroups = [AVNavigationMarkersGroup(title: nil, timedNavigationMarkers: groups)]
        }

        /// Each chapter's frame as JPEG data, by its place in the list; a chapter without one is left out.
        @concurrent
        private static func pictures(for chapters: [VideoChapter]) async -> [Int: Data] {
            await withTaskGroup(of: (Int, Data?).self) { group in
                for (index, chapter) in chapters.enumerated() {
                    guard let url = chapter.thumbnail?.url(pixels: 480) else { continue }
                    group.addTask {
                        let data = try? await URLSession.shared.data(from: url).0
                        return (index, data.flatMap { UIImage(data: $0)?.jpegData(compressionQuality: 0.85) })
                    }
                }
                var pictures: [Int: Data] = [:]
                for await (index, data) in group { pictures[index] = data }
                return pictures
            }
        }

        /// A few seconds of the system's own button over the video, as for an intro, that plays the part
        /// just jumped over after all.
        private func offerWayBack(to segment: SponsorSegment) {
            wayBack?.cancel()
            controller?.contextualActions = [
                UIAction(title: "Undo Skip", image: UIImage(systemName: "arrow.uturn.backward")) { [weak self] _ in
                    self?.wayBack?.cancel()
                    self?.controller?.contextualActions = []
                    self?.control.seek(to: segment.start)
                },
            ]
            wayBack = Task { [weak self] in
                try? await Task.sleep(for: .seconds(6))
                guard !Task.isCancelled else { return }
                self?.controller?.contextualActions = []
            }
        }

        /// Counts down to the next video over the one that ended, in place of any sheet still open.
        private func offer(_ next: Video) {
            guard let controller else { return }
            guard controller.presentedViewController == nil else {
                controller.dismiss(animated: true) { [weak self] in self?.offer(next) }
                return
            }
            present(TVUpNext(video: next) { [weak self] in
                self?.controller?.dismiss(animated: true) { self?.onNext(next) }
            } cancel: { [weak self] in
                self?.controller?.dismiss(animated: true)
            })
        }

        /// A sheet over the video, which plays on behind it; the remote's Back closes it.
        func present(_ sheet: some View) {
            guard let controller, controller.presentedViewController == nil else { return }
            let host = UIHostingController(rootView: sheet)
            host.view.backgroundColor = .clear
            host.modalPresentationStyle = .overFullScreen
            host.modalTransitionStyle = .crossDissolve
            controller.present(host, animated: true)
        }

        func report() {
            guard let player, let duration = player.currentItem?.duration.seconds, duration.isFinite, duration > 0 else { return }
            onProgress(player.currentTime().seconds, duration)
        }

        func stop() {
            report()
            wayBack?.cancel()
            chapterPictures?.cancel()
            player?.pause()
            if let observer { player?.removeTimeObserver(observer) }
            if let clock { player?.removeTimeObserver(clock) }
            if let ended { NotificationCenter.default.removeObserver(ended) }
            observer = nil
            clock = nil
            ended = nil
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

import KodaCore
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// A video's 16:9 frame: YouTube's 1280-wide image, or the 320-wide one every video has when
/// that's missing. Laid out by a shape so the image never sets its own size.
struct VideoThumbnail: View {
    let video: Video
    var cornerRadius: CGFloat = 12
    /// The width it's drawn at, for the pixels to load.
    var width: CGFloat = 400
    /// The bar showing how far it was watched; off inside the player, which has its own.
    var showsProgress = true
    /// On the iPhone and iPad, in a feed that scrolls up and down: a drag sideways across the frame
    /// flips through the video's frames, as the Mac's hover preview plays it.
    var scrubs = false
    /// A small badge in the corner when the video has saved moments or a summary: where you're choosing
    /// what to open (Watch Later, Liked Videos, History), not in every feed.
    var showsMark = false
    /// Uploaded since the feed was last left (Subscriptions): a small "New" badge in the corner.
    var isNew = false
    @Environment(\.displayScale) private var scale
    @Environment(\.colorScheme) private var colorScheme
    @Environment(Library.self) private var library
    @Environment(AppModel.self) private var app
    @State private var image: PlatformImage?
    @State private var storyboard: VideoStoryboard?
    @State private var storyboardAsked = false
    /// How far across the frame the finger is while scrubbing, 0 to 1.
    @State private var scrubFraction: Double?
    /// Where the last scrub stopped, offered for a few seconds as "Play from…".
    @State private var playFrom: TimeInterval?
    @State private var frameWidth: CGFloat = 1

    /// Lists' thumbnails preview on hover; the player's and the mini players' (which hide the
    /// progress bar) are already the video.
    private var previews: Bool { Platform.isMac && showsProgress && app.settings.previewsVideosOnHover }

    /// Watched to the end: the picture steps back into the page, so a feed shows what's new at a glance.
    private var finished: Bool {
        showsProgress && !video.isLive && (library.videoProgress[video.id]?.fraction ?? 0) >= 0.9
    }

    var body: some View {
        Rectangle()
            .fill(.quaternary)
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                if let image {
                    Image(platformImage: image).resizable().scaledToFill().opacity(finished ? 0.5 : 1).transition(.opacity)
                }
            }
            #if os(macOS)
            .overlay { if previews { HoverPreviewLayer(video: video) } }
            #endif
            .overlay { scrubFrame }
            .overlay(alignment: .bottom) { progress }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { frameWidth = max($0, 1) }
            .clipShape(.rect(cornerRadius: cornerRadius, style: .continuous))
            // A hairline edge so a frame that matches the page (a dark scene on a dark page) still reads
            // as a card. Not inside the player, which has none.
            .overlay {
                if showsProgress {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.14), lineWidth: 2 / scale)
                }
            }
            // A soft lift, cast by a plain shape behind the picture. Deeper on the dark themes, where a
            // black shadow has little to darken.
            .background {
                if showsProgress {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(.black)
                        .shadow(color: .black.opacity(colorScheme == .dark ? 0.45 : 0.14), radius: 5, y: 2)
                }
            }
            .overlay(alignment: .bottomTrailing) { badge }
            .overlay(alignment: .topLeading) { mark }
            .overlay(alignment: .topLeading) { newDot }
            .overlay(alignment: .bottom) { playFromChip }
            .sidewaysScrub(isEnabled: canScrub,
                           began: { playFrom = nil; loadStoryboard() },
                           moved: { scrubFraction = min(1, max(0, $0 / frameWidth)) },
                           ended: { finishScrub() })
            .task(id: playFrom) {
                guard playFrom != nil else { return }
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.2)) { playFrom = nil }
            }
            .task(id: video.id) {
                guard !video.id.hasPrefix("placeholder") else { return }
                let pixels = Int((width * scale).rounded(.up))
                // The sharp frame only where it's drawn big enough to need it.
                let urls = pixels > 400 ? [video.thumbnailURL, video.fallbackThumbnailURL] : [video.fallbackThumbnailURL, video.thumbnailURL]
                for url in urls {
                    if let hit = ImagePipeline.shared.cached(url, pixels: pixels) {
                        image = hit
                        return
                    }
                    if let loaded = await ImagePipeline.shared.image(url, pixels: pixels) {
                        withAnimation(.easeOut(duration: 0.2)) { image = loaded }
                        return
                    }
                }
            }
            .onHover { over in
                guard previews, !video.id.hasPrefix("placeholder") else { return }
                app.videoPreview.hover(video, isOver: over, music: app.music)
            }
            .onDisappear { if previews { app.videoPreview.hover(video, isOver: false, music: app.music) } }
            .accessibilityHidden(true)
    }

    /// One badge at most, the one that is the listener's own first: kept moments, then a summary.
    @ViewBuilder
    private var mark: some View {
        if showsMark, let symbol = markSymbol {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(.black.opacity(0.62), in: .circle)
                .padding(7)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private var newDot: some View {
        if isNew {
            // Dark like the duration badge opposite, so it reads on any picture and any accent colour.
            HStack(spacing: 5) {
                Circle().fill(Color.accentColor).frame(width: 7, height: 7)
                Text("New").font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(.black.opacity(0.62), in: .capsule)
            .padding(8)
            .accessibilityHidden(true)
        }
    }

    private var markSymbol: String? {
        if library.savedMoments.contains(where: { $0.video.id == video.id }) { return "bookmark.fill" }
        if let digest = app.digests.digests[video.id], !digest.summary.isEmpty { return "sparkles" }
        return nil
    }

    private var canScrub: Bool {
        scrubs && !Platform.isMac && !video.isLive && (video.duration ?? 0) > 0 && !video.id.hasPrefix("placeholder")
    }

    /// Letting go puts the thumbnail back; where it stopped stays on offer, unless it was near the start.
    private func finishScrub() {
        let seconds = (scrubFraction ?? 0) * (video.duration ?? 0)
        withAnimation(.easeOut(duration: 0.15)) {
            scrubFraction = nil
            playFrom = seconds >= 5 ? seconds : nil
        }
    }

    @ViewBuilder
    private var playFromChip: some View {
        if let seconds = playFrom, scrubFraction == nil {
            // Not a Button: inside the card's NavigationLink the link took the tap and opened the video
            // from the start. A high-priority tap wins over the link around it.
            Label("Play from \(Duration.seconds(seconds).formatted(seconds >= 3600 ? .time(pattern: .hourMinuteSecond) : .time(pattern: .minuteSecond)))",
                  systemImage: "play.fill")
                .font(.scaled(.caption).weight(.semibold).monospacedDigit())
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(.black.opacity(0.78), in: .capsule)
                .foregroundStyle(.white)
                .contentShape(.capsule)
                .highPriorityGesture(TapGesture().onEnded {
                    playFrom = nil
                    app.play(video, at: seconds)
                })
                .accessibilityAddTraits(.isButton)
                .padding(.bottom, 14)
            .transition(.scale(scale: 0.9).combined(with: .opacity))
        }
    }

    /// The frame under the finger and its time. The thumbnail stays until the first frame has arrived.
    @ViewBuilder
    private var scrubFrame: some View {
        if let fraction = scrubFraction, let duration = video.duration,
           let frame = storyboard?.frame(at: fraction * duration, duration: duration) {
            StoryboardFrame(frame: frame)
                .overlay(alignment: .bottom) {
                    VStack(spacing: 6) {
                        Text(Duration.seconds(fraction * duration).formatted(duration >= 3600 ? .time(pattern: .hourMinuteSecond) : .time(pattern: .minuteSecond)))
                            .font(.scaled(.caption).weight(.semibold).monospacedDigit())
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(.black.opacity(0.75), in: .capsule)
                            .foregroundStyle(.white)
                        GeometryReader { geometry in
                            ZStack(alignment: .leading) {
                                Rectangle().fill(.black.opacity(0.35))
                                Rectangle().fill(.white).frame(width: geometry.size.width * fraction)
                            }
                        }
                        .frame(height: 3)
                    }
                }
                .transition(.opacity)
                .accessibilityHidden(true)
        }
    }

    /// The frames come with the video's stream, which the player asks for anyway and the resolver keeps;
    /// asked once, on the first drag, and not again for a video that has none.
    private func loadStoryboard() {
        guard storyboard == nil, !storyboardAsked else { return }
        storyboardAsked = true
        Task { storyboard = (try? await app.music.videoStream(video.id))?.storyboard }
    }

    /// How far it was watched, along the foot of the frame, as YouTube draws it.
    @ViewBuilder
    private var progress: some View {
        if showsProgress, !video.isLive, let fraction = library.videoProgress[video.id]?.fraction, fraction > 0.01 {
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Rectangle().fill(.black.opacity(0.35))
                    Rectangle().fill(.red).frame(width: geometry.size.width * fraction)
                }
            }
            .frame(height: 3)
            .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private var badge: some View {
        if video.isLive {
            Label("Live", systemImage: "dot.radiowaves.left.and.right")
                .labelStyle(.titleAndIcon)
                .font(.scaled(.caption2).weight(.bold))
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(.red, in: .capsule)
                .foregroundStyle(.white)
                .padding(6)
        } else if let duration = video.duration {
            // On a small thumbnail (beside a title in a list) the badge shrinks with it.
            let compact = width < 150
            Text(Duration.seconds(duration).formatted(duration >= 3600 ? .time(pattern: .hourMinuteSecond) : .time(pattern: .minuteSecond)))
                .font(compact ? .system(size: 9, weight: .semibold).monospacedDigit() : .scaled(.caption2).weight(.semibold).monospacedDigit())
                .padding(.horizontal, compact ? 4 : 6)
                .padding(.vertical, compact ? 1.5 : 3)
                .background(.black.opacity(0.75), in: .rect(cornerRadius: compact ? 4 : 5, style: .continuous))
                .foregroundStyle(.white)
                .padding(compact ? 3 : 6)
                .padding(.bottom, library.videoProgress[video.id] == nil ? 0 : 3)
        }
    }
}

/// The spinner at the end of a list that pages. It asks for the next page whenever it comes into
/// view, and again after each page while it's still in view. A `.task` on the spinner ran once,
/// when it was made: in a page that isn't lazy (the Mac's) that was at once, so scrolling down
/// found a spinner that never loaded anything.
struct LoadMoreTrigger: View {
    let load: () async -> Void
    @State private var isVisible = false
    @State private var round = 0

    private struct Key: Equatable {
        let visible: Bool
        let round: Int
    }

    var body: some View {
        ProgressView()
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .onScrollVisibilityChange(threshold: 0.01) { isVisible = $0 }
            .task(id: Key(visible: isVisible, round: round)) {
                guard isVisible else { return }
                await load()
                // A breath between pages, so a page that adds nothing (or fails) isn't asked again at once.
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                round += 1
            }
    }
}

/// A channel's round picture.
struct ChannelAvatar: View {
    let avatar: Artwork?
    var size: CGFloat = 36

    var body: some View {
        ArtworkView(artwork: avatar, size: size, circle: true)
            .frame(width: size, height: size)
    }
}

/// A video in a feed or grid: the frame, then the channel's picture beside the title and byline.
struct VideoCard: View {
    let video: Video
    var width: CGFloat = 400
    var showsChannel = true
    /// Whether the frame flips through the video when dragged sideways (see `VideoThumbnail.scrubs`).
    var scrubs = false
    @Environment(AppModel.self) private var app
    var showsMark = false
    var isNew = false
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VideoThumbnail(video: video, width: width, scrubs: scrubs, showsMark: showsMark, isNew: isNew)
                .zoomSource(.video(video), shape: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    // Save for later without opening it, under the pointer, as YouTube's cards offer.
                    if Platform.isMac, hovering {
                        WatchLaterBadge(video: video)
                            .padding(8)
                            .transition(.opacity)
                    }
                }
            HStack(alignment: .top, spacing: 10) {
                if showsChannel, let channelID = video.channel?.id {
                    // The picture and channel name open the channel; the title still opens the video.
                    Button { app.open(.channel(id: channelID, name: video.channel?.name ?? video.byline)) } label: {
                        ChannelAvatar(avatar: video.channel?.avatar, size: Platform.isMac ? CGFloat(34).scaled : 34)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Go to \(video.channel?.name ?? "channel")")
                } else if showsChannel {
                    ChannelAvatar(avatar: video.channel?.avatar, size: Platform.isMac ? CGFloat(34).scaled : 34)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(video.title)
                        .font(.scaled(.subheadline).weight(.semibold))
                        .lineLimit(2, reservesSpace: true)
                        .multilineTextAlignment(.leading)
                        // A grid cell otherwise held the title to one line and an ellipsis.
                        .fixedSize(horizontal: false, vertical: true)
                    Text(showsChannel ? video.byline : [video.views, video.published].compactMap { $0 }.joined(separator: " · "))
                        .font(.scaled(.caption))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
        }
        .contentShape(.rect)
        .onHover { over in withAnimation(.easeOut(duration: 0.15)) { hovering = over } }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(isNew ? "New, \(video.title), \(video.byline)" : "\(video.title), \(video.byline)")
    }
}

/// A video in a list beside other things: a small frame and the details to its right (Up Next).
struct VideoRow: View {
    let video: Video
    var thumbnailWidth: CGFloat = 156
    var showsMark = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VideoThumbnail(video: video, cornerRadius: 9, width: thumbnailWidth, showsMark: showsMark)
                .zoomSource(.video(video), shape: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .frame(width: thumbnailWidth)
            VStack(alignment: .leading, spacing: 3) {
                Text(video.title)
                    .font(.scaled(.subheadline).weight(.medium))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if let channel = video.channel?.name {
                    Text(channel).font(.scaled(.caption)).foregroundStyle(.secondary).lineLimit(1)
                }
                let stats = [video.views, video.published].compactMap { $0 }.joined(separator: " · ")
                if !stats.isEmpty {
                    Text(stats).font(.scaled(.caption)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// What a video's context menu offers wherever it's listed: lining it up after the one playing,
/// saving it, sharing it and going to its channel.
struct VideoMenuItems: View {
    let video: Video
    /// Offered where videos are suggested (Home, Up Next): Not Interested, for the video or its channel.
    var offersHiding = false
    @Environment(AppModel.self) private var app
    @Environment(Library.self) private var library

    @Environment(\.openURL) private var openURL

    var body: some View {
        // A queue follows a video that's on; with none, a tap on the video is how it starts.
        let playback = app.videos
        if let current = playback.current, current.id != video.id, !video.id.hasPrefix("placeholder") {
            Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") { playback.queueNext(video) }
            if playback.isQueued(video) {
                Button("Remove from Queue", systemImage: "minus.circle") { playback.removeFromQueue([video.id]) }
            } else {
                Button("Add to Queue", systemImage: "text.line.last.and.arrowtriangle.forward") { playback.queueLast(video) }
            }
            Divider()
        }
        WatchLaterButton(video: video)
        if library.isSetAside(video.id) {
            Button("Put Back", systemImage: "arrow.uturn.backward") { withAnimation(.smooth) { library.restore(setAside: video.id) } }
        } else if app.watchLater[video.id] == true {
            Button("Set Aside", systemImage: "archivebox") { withAnimation(.smooth) { library.setAside(video) } }
        }
        AddToVideoPlaylistMenu(video: video)
        if app.canAskVideos, !video.id.hasPrefix("placeholder") {
            Button("Ask About Video…", systemImage: "apple.intelligence") {
                app.askRequest = VideoAskRequest(video: video, music: app.music) { [app, video] in app.indexTranscript($0, of: video) }
            }
            Button("Copy Transcript", systemImage: "doc.on.doc") {
                Task { await app.copyTranscript(of: video) }
            }
        }
        if let notes = app.notes(for: video) {
            ShareLink(item: notes, subject: Text(video.title)) { Label("Export Notes", systemImage: "note.text") }
        }
        #if os(iOS)
        if !video.id.hasPrefix("placeholder") { PlayOnAppleTVMenu(video: video) }
        #endif
        VideoDownloadMenuItem(video: video)
        Divider()
        ShareLink(item: video.watchURL, subject: Text(video.title)) { Label("Share", systemImage: "square.and.arrow.up") }
        Button("Copy Link", systemImage: "link") { PlatformImages.copy(video.watchURL) }
        Button("Open on YouTube", systemImage: "safari") { openURL(video.watchURL) }
        if !video.id.hasPrefix("placeholder") { SendToDeviceMenu(item: CloudSendItem(video: video)) }
        if let channel = video.channel, let id = channel.id {
            Button("Go to Channel", systemImage: "person.crop.square") { app.open(.channel(id: id, name: channel.name)) }
        }
        if offersHiding, !video.id.hasPrefix("placeholder") {
            Divider()
            if let channel = video.channel {
                Menu("Not Interested", systemImage: "hand.thumbsdown") {
                    Button("This Video", systemImage: "play.rectangle") { withAnimation(.smooth) { library.hide(video) } }
                    Button("Videos from \(channel.name)", systemImage: "person.crop.circle.badge.minus") { withAnimation(.smooth) { library.hide(channel: channel) } }
                }
            } else {
                Button("Not Interested", systemImage: "hand.thumbsdown") { withAnimation(.smooth) { library.hide(video) } }
            }
        }
    }
}

/// The clock on a card's thumbnail: one click saves it to Watch Later (or takes it out).
struct WatchLaterBadge: View {
    let video: Video
    @Environment(AppModel.self) private var app
    @State private var sending = false

    var body: some View {
        if app.roster.active.isSignedIn, !video.id.hasPrefix("placeholder") {
            let saved = app.watchLater[video.id] == true
            Button {
                sending = true
                Task {
                    _ = await app.setWatchLater(video.id, !saved)
                    sending = false
                }
            } label: {
                Image(systemName: saved ? "checkmark" : "clock")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .contentTransition(.symbolEffect(.replace))
                    .opacity(sending ? 0.5 : 1)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.tint(.black.opacity(0.35)).interactive(), in: .circle)
            .help(saved ? "Remove from Watch Later" : "Save to Watch Later")
            .accessibilityLabel(saved ? "Remove from Watch Later" : "Save to Watch Later")
        }
    }
}

/// Save to Watch Later, or Remove from Watch Later once it's known to be there; signed in only.
/// From any video's menu, without playing it, as YouTube's Save is.
struct WatchLaterButton: View {
    let video: Video
    @Environment(AppModel.self) private var app

    var body: some View {
        if app.roster.active.isSignedIn, !video.id.hasPrefix("placeholder") {
            let saved = app.watchLater[video.id] == true
            Button(saved ? "Remove from Watch Later" : "Save to Watch Later",
                   systemImage: saved ? "clock.badge.xmark" : "clock.badge.checkmark") {
                Task { _ = await app.setWatchLater(video.id, !saved) }
            }
        }
    }
}

extension Video {
    /// The stand-ins a feed draws, redacted, while it loads.
    static let placeholders = (0..<8).map {
        Video(id: "placeholder-\($0)", title: "A video title that runs to two lines", channel: ChannelRef(id: nil, name: "Channel name"),
              views: "1.2M views", published: "2 days ago")
    }
}

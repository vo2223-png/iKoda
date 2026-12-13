import KodaCore
import MediaPlayer
import SwiftUI

/// The playing video on the Lock Screen and in Control Center: its title, channel, picture and
/// time, and the buttons (play, pause, skip, the scrubber) that drive it, as the songs have.
/// The songs' player publishes its own entry and answers the same system commands, so while a video
/// has the Lock Screen it steps aside (`Player.yieldsRemoteControl`, set through `onOwnerChange`),
/// and takes it back when a song plays. Without that the Lock Screen kept showing the last song,
/// and its play button played the song.
@MainActor
final class VideoLockScreen {
    private weak var playback: VideoPlayback?
    /// The video has the Lock Screen: from the moment it starts until it's closed or a song plays.
    private(set) var isActive = false
    private var hasRegisteredCommands = false
    /// What was last published, to publish again only when it changed (the Lock Screen runs its
    /// own clock from the elapsed time and rate).
    private var published: (id: String, playing: Bool, duration: Int, speed: Float)?
    private var publishedTime: TimeInterval = 0
    private var publishedDate = Date.distantPast
    private var artworkFor: URL?

    init(playback: VideoPlayback) {
        self.playback = playback
    }

    // MARK: Owning the Lock Screen

    func claim() {
        guard playback != nil else { return }
        if !isActive {
            isActive = true
            registerCommands()
            applyCommandAvailability()
            playback?.onLockScreenOwnerChange?(true)
        }
        publish()
    }

    func release() {
        guard isActive else { return }
        isActive = false
        published = nil
        artworkFor = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        playback?.onLockScreenOwnerChange?(false)
    }

    /// Every tick of the player: publish again on a change, or when the time jumped (a seek).
    func tick() {
        guard isActive, let playback, let id = playback.current?.id else { return }
        let key = (id: id, playing: playback.isPlaying, duration: Int(playback.duration.rounded()), speed: playback.speed)
        guard let published, published == key else { return publish() }
        let expected = publishedTime + (key.playing ? Date().timeIntervalSince(publishedDate) * Double(key.speed) : 0)
        if abs(playback.time - expected) > 1.5 { publish() }
    }

    // MARK: Now Playing

    private func publish() {
        guard isActive, let playback, let video = playback.current else { return }
        let infoCenter = MPNowPlayingInfoCenter.default()
        var info = infoCenter.nowPlayingInfo ?? [:]
        if info[MPNowPlayingInfoPropertyExternalContentIdentifier] as? String != video.id {
            info = [:]
            artworkFor = nil
        }
        info[MPNowPlayingInfoPropertyExternalContentIdentifier] = video.id
        info[MPMediaItemPropertyTitle] = video.title
        info[MPMediaItemPropertyArtist] = video.channel?.name
        info[MPNowPlayingInfoPropertyMediaType] = MPNowPlayingInfoMediaType.video.rawValue
        info[MPNowPlayingInfoPropertyIsLiveStream] = playback.isLive
        if !playback.isLive, playback.duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = playback.duration }
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = playback.time
        info[MPNowPlayingInfoPropertyPlaybackRate] = playback.isPlaying ? Double(playback.speed) : 0
        info[MPNowPlayingInfoPropertyDefaultPlaybackRate] = Double(playback.speed)
        infoCenter.nowPlayingInfo = info
        infoCenter.playbackState = playback.isPlaying ? .playing : .paused
        published = (video.id, playback.isPlaying, Int(playback.duration.rounded()), playback.speed)
        publishedTime = playback.time
        publishedDate = Date()

        let url = video.thumbnailURL
        if artworkFor != url, let loader = playback.artworkLoader {
            artworkFor = url
            let id = video.id
            Task {
                guard let artwork = await loader(url), isActive, playback.current?.id == id else { return }
                var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
                info[MPMediaItemPropertyArtwork] = artwork
                MPNowPlayingInfoCenter.default().nowPlayingInfo = info
            }
        }
    }

    // MARK: Commands

    /// A video is skipped by seconds, as its own buttons do, and has no next or previous song.
    private func applyCommandAvailability() {
        let center = MPRemoteCommandCenter.shared()
        let seconds = NSNumber(value: playback?.skipInterval() ?? 10)
        center.skipForwardCommand.preferredIntervals = [seconds]
        center.skipBackwardCommand.preferredIntervals = [seconds]
        center.skipForwardCommand.isEnabled = true
        center.skipBackwardCommand.isEnabled = true
        center.nextTrackCommand.isEnabled = false
        center.previousTrackCommand.isEnabled = false
        center.changeShuffleModeCommand.isEnabled = false
        center.changeRepeatModeCommand.isEnabled = false
        center.changePlaybackPositionCommand.isEnabled = playback?.isLive == false
    }

    /// Once: the handlers stay and do nothing unless the video has the Lock Screen.
    private func registerCommands() {
        guard !hasRegisteredCommands else { return }
        hasRegisteredCommands = true
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { @Sendable [weak self] _ in
            Task { @MainActor in if self?.isActive == true { self?.playback?.resume() } }
            return .success
        }
        center.pauseCommand.addTarget { @Sendable [weak self] _ in
            Task { @MainActor in if self?.isActive == true { self?.playback?.pause() } }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { @Sendable [weak self] _ in
            Task { @MainActor in if self?.isActive == true { self?.playback?.togglePlay() } }
            return .success
        }
        center.skipForwardCommand.addTarget { @Sendable [weak self] event in
            let seconds = (event as? MPSkipIntervalCommandEvent)?.interval ?? 10
            Task { @MainActor in if self?.isActive == true { self?.playback?.skip(by: seconds) } }
            return .success
        }
        center.skipBackwardCommand.addTarget { @Sendable [weak self] event in
            let seconds = (event as? MPSkipIntervalCommandEvent)?.interval ?? 10
            Task { @MainActor in if self?.isActive == true { self?.playback?.skip(by: -seconds) } }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { @Sendable [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let time = event.positionTime
            Task { @MainActor in if self?.isActive == true { self?.playback?.seek(to: time) } }
            return .success
        }
    }
}

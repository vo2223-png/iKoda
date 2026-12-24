import AVFoundation
import KodaCore
import Observation

/// What the player's Info panel sees and does: where the video is, jumping to a time, pausing, and
/// skimming, which plays only the passages of a `SkimPlan` and jumps over what lies between. It also
/// jumps over the sponsored parts it is given.
@MainActor
@Observable
final class TVPlayerControl {
    private(set) var time: TimeInterval = 0
    private(set) var duration: TimeInterval = 0
    private(set) var plan: SkimPlan?
    /// Observed, so the words start and stop filling with the video; the clock also ticks as it plays or pauses.
    private(set) var isPlaying = false
    /// The sponsored parts to jump over, once they are known.
    @ObservationIgnored var skips = SponsorSkips()
    /// Told of each part jumped over, so the player can offer the way back.
    @ObservationIgnored var onSkip: ((SponsorSegment) -> Void)?
    @ObservationIgnored private weak var player: AVPlayer?
    /// A jump is under way, so the next ticks, which still show the old time, don't start another.
    @ObservationIgnored private var jumping = false

    var isSkimming: Bool { plan != nil }

    func attach(_ player: AVPlayer) { self.player = player }

    /// The player's clock as it stands, for filling words smoothly; `time` moves twice a second.
    var now: TimeInterval {
        let seconds = player?.currentTime().seconds ?? time
        return seconds.isFinite ? seconds : time
    }

    /// The player's clock, a couple of times a second.
    func tick(_ seconds: TimeInterval, duration known: TimeInterval?) {
        if seconds.isFinite { time = seconds }
        let playing = (player?.rate ?? 0) != 0
        if isPlaying != playing { isPlaying = playing }
        if let known, known.isFinite, known > 0 { duration = known }
        guard !jumping else { return }
        if playing, let segment = skips.leave(at: time) {
            jump(to: segment.end)
            onSkip?(segment)
            return
        }
        guard let plan else { return }
        switch plan.step(at: time) {
        case .play: break
        case .jump(let target): jump(to: target)
        case .finished: self.plan = nil
        }
    }

    /// Goes where the viewer chose, a sponsored part included.
    func seek(to seconds: TimeInterval) {
        skips.allow(at: seconds)
        jump(to: seconds)
    }

    private func jump(to seconds: TimeInterval) {
        guard let player else { return }
        jumping = true
        time = seconds
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in self?.jumping = false }
        }
        player.play()
    }

    func pause() { player?.pause() }

    /// The speed it plays at, now if it is playing and whenever it plays again.
    func setSpeed(_ speed: Float) {
        guard let player else { return }
        player.defaultRate = speed
        if player.rate != 0 { player.rate = speed }
    }

    func togglePlayback() {
        guard let player else { return }
        if player.rate == 0 { player.play() } else { player.pause() }
    }

    func startSkim(_ plan: SkimPlan) {
        self.plan = plan
        player?.play()
        tick(time, duration: nil)
    }

    func stopSkim() { plan = nil }
}

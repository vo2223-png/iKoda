import AVFoundation
import KodaCore
import Observation

/// What the player's Info panel sees and does: where the video is, jumping to a time, pausing, and
/// skimming, which plays only the passages of a `SkimPlan` and jumps over what lies between.
@MainActor
@Observable
final class TVPlayerControl {
    private(set) var time: TimeInterval = 0
    private(set) var duration: TimeInterval = 0
    private(set) var plan: SkimPlan?
    /// Observed, so the words start and stop filling with the video; the clock also ticks as it plays or pauses.
    private(set) var isPlaying = false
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
        guard let plan, !jumping else { return }
        switch plan.step(at: time) {
        case .play: break
        case .jump(let target): seek(to: target)
        case .finished: self.plan = nil
        }
    }

    func seek(to seconds: TimeInterval) {
        guard let player else { return }
        jumping = true
        time = seconds
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in self?.jumping = false }
        }
        player.play()
    }

    func pause() { player?.pause() }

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

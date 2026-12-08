import Foundation
import KodaCore

/// Offers what's playing to the listener's other devices through Handoff, between iPhone, iPad and
/// Mac signed in to the same Apple Account: the song or video, and where it has got to. The device
/// that takes it up plays it from there (`AppModel.continueListening`).
///
/// The activity is made when the thing playing changes and holds only its id; the position is put in
/// when the system asks for it (`HandoffSource`), so it's the moment's, not the one the activity was
/// made at, and nothing is rewritten while the song plays.
@MainActor
final class HandoffPublisher {
    static let activityType = "com.vullnetosmani.koda.listening"

    enum Kind: String {
        case song, video
    }

    private let player: Player
    private let videos: VideoPlayback
    private let source = HandoffSource()
    private var activity: NSUserActivity?
    private var offered: (kind: Kind, id: String)?

    init(player: Player, videos: VideoPlayback) {
        self.player = player
        self.videos = videos
        source.publisher = self
        observe()
    }

    /// What the other devices would take up: a video that plays, else the song, else a video that's
    /// only paused (songs pause while a video plays, so a paused video beside a song is the older).
    private var playing: (kind: Kind, id: String)? {
        if let video = videos.current, videos.isPlaying || player.current == nil { return (.video, video.id) }
        if let song = player.current { return (.song, song.id) }
        return nil
    }

    private func observe() {
        withObservationTracking({
            _ = player.current
            _ = videos.current
            _ = videos.isPlaying
        }, onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        })
        publish()
    }

    private func publish() {
        let now = playing
        guard now?.kind != offered?.kind || now?.id != offered?.id else { return }
        offered = now
        activity?.invalidate()
        activity = nil
        guard let now else { return }
        let activity = NSUserActivity(activityType: Self.activityType)
        activity.isEligibleForHandoff = true
        activity.requiredUserInfoKeys = ["kind", "id", "position"]
        activity.userInfo = ["kind": now.kind.rawValue, "id": now.id, "position": 0.0]
        activity.delegate = source
        activity.needsSave = true
        activity.becomeCurrent()
        self.activity = activity
    }

    /// Puts the position of the moment into the activity, as the system is about to send it.
    fileprivate func fill() {
        guard let activity, let playing, playing.kind == offered?.kind, playing.id == offered?.id else { return }
        let position = playing.kind == .song ? player.position() : videos.time
        activity.addUserInfoEntries(from: ["position": position])
        // The system clears the flag as it saves; the position moves on, so keep it asking.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            self?.activity?.needsSave = true
        }
    }
}

/// The system's request for fresh state arrives on a thread of its own choosing; the answer is
/// the main actor's.
final class HandoffSource: NSObject, NSUserActivityDelegate {
    weak var publisher: HandoffPublisher?

    nonisolated func userActivityWillSave(_ userActivity: NSUserActivity) {
        // Only one activity is ever offered, so which one is asking needs no looking at.
        let fill = { @Sendable in
            MainActor.assumeIsolated { self.publisher?.fill() }
        }
        if Thread.isMainThread { fill() } else { DispatchQueue.main.sync(execute: fill) }
    }
}

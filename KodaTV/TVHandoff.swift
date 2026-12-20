import Foundation

/// Offers the video playing here to the listener's iPhone, iPad and Mac through Handoff, as they offer
/// theirs to each other: the same activity type and keys, so `AppModel.continueListening` takes it up
/// from where it had got to. Made once a video plays, its position kept current as the player reports it,
/// and ended when the player closes.
@MainActor
final class TVHandoff {
    /// `HandoffPublisher.activityType`, in the iPhone app.
    private static let activityType = "com.vullnetosmani.koda.listening"

    private var activity: NSUserActivity?
    private var videoID: String?

    func offer(_ videoID: String, at position: TimeInterval) {
        if activity == nil || self.videoID != videoID {
            activity?.invalidate()
            let activity = NSUserActivity(activityType: Self.activityType)
            activity.isEligibleForHandoff = true
            activity.requiredUserInfoKeys = ["kind", "id", "position"]
            activity.userInfo = ["kind": "video", "id": videoID, "position": position]
            activity.becomeCurrent()
            self.activity = activity
            self.videoID = videoID
        } else {
            activity?.addUserInfoEntries(from: ["position": position])
        }
    }

    func end() {
        activity?.invalidate()
        activity = nil
        videoID = nil
    }
}

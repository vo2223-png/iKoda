import Foundation
import KodaCore

/// What an iPhone paired with this Apple TV may ask of it, and the queue it fills.
extension TVModel {
    private static let queueLimit = 25

    func obey(_ action: TVLink.RemoteAction) -> TVLink.RemoteStatus {
        guard !isLocked else { return TVLink.RemoteStatus(isLocked: true) }
        let control = nowPlaying?.control
        switch action {
        case .status: break
        case .togglePlayback: control?.togglePlayback()
        case .skip(let seconds): if let control { control.seek(to: max(0, control.now + seconds)) }
        case .speed(let speed):
            playbackSpeed = min(2, max(0.5, speed))
            control?.setSpeed(playbackSpeed)
        case .next: if !queue.isEmpty { skipsToNext += 1 }
        case .enqueue(let video):
            if nowPlaying == nil {
                play(video, from: resumePoint(of: video) ?? 0)
            } else if queue.count < Self.queueLimit, !queue.contains(where: { $0.id == video.id }) {
                queue.append(video)
            }
        case .remove(let id): queue.removeAll { $0.id == id }
        case .search(let words):
            // tvOS hands focus back to the card a closing cover came from, which selects that card's tab
            // again. Rebuilt tabs have no such card.
            if playRequest != nil || pageVideo != nil || searchScreen != nil { tabsRevision += 1 }
            playRequest = nil
            pageVideo = nil
            searchScreen = nil
            tab = .search
            typedSearch = words
        }
        return TVLink.RemoteStatus(playing: nowPlaying?.video, time: control?.now ?? 0, duration: control?.duration ?? 0,
                                   isPlaying: control?.isPlaying ?? false, speed: playbackSpeed, queue: queue)
    }

    func takeQueued() -> Video? { queue.isEmpty ? nil : queue.removeFirst() }

}

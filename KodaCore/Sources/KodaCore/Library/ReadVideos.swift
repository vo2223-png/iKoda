import Foundation
import Observation

/// Every video Koda has read the words of, plus what was watched: what a smart list is asked of.
/// Read off the device when a page that needs it opens, then kept, so a list's count costs nothing.
@MainActor
@Observable
public final class ReadVideos {
    public private(set) var videos: [Video] = []
    /// What Home's "From Your Library" shelf shows.
    public private(set) var resurfaced: [Video] = []

    public init() {}

    /// Home's shelf: kept a while ago and not watched, a different few each day.
    public func refreshResurfaced(library: Library, digests: [String: VideoDigest]) async {
        guard let directory = library.directory else { return resurfaced = [] }
        let watched = Set(library.watched.map(\.id)).union(library.videoProgress.keys)
        let aside = Set(library.setAside.map(\.id))
        let summarized = Set(digests.filter { !$0.value.summary.isEmpty }.keys)
        let picked = await Task.detached(priority: .utility) {
            Resurface.pick(from: TranscriptIndex.kept(in: directory), watched: watched, setAside: aside, summarized: summarized)
        }.value
        resurfaced = library.offerable(picked)
    }

    /// `transcripts` is where the index lies when that isn't the library's own folder (the Apple TV).
    public func reload(library: Library, transcripts: URL? = nil) async {
        let watched = library.watched
        let directory = transcripts ?? library.directory
        let found = await Task.detached(priority: .utility) { () -> [Video] in
            var seen = Set<String>()
            var all: [Video] = []
            for video in (directory.map { TranscriptIndex.kept(in: $0).map(\.video) } ?? []) + watched where seen.insert(video.id).inserted {
                all.append(video)
            }
            return all
        }.value
        videos = found
    }

    public func matches(_ list: SmartList, library: Library, digests: [String: VideoDigest]) -> [Video] {
        let watched = Set(library.watched.map(\.id)).union(library.videoProgress.keys)
        return library.offerable(videos).filter {
            list.includes($0, digest: digests[$0.id], watched: watched.contains($0.id)) && !library.isSetAside($0.id)
        }
    }
}

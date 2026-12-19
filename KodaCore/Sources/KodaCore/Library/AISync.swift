import Foundation

/// What one device wrote of the text its AI made, for the others to read: summaries and topics,
/// chapter lines and comment insights.
nonisolated struct AIFile: Codable, Sendable {
    var format = 1
    var device: String
    var digests: [String: VideoDigest]
    var chapters: [String: ChapterSummaries]
    var insights: [String: StoredInsight]
}

/// Brings the AI text of a profile's other devices into this one, so a summary paid for on the phone
/// is on the iPad too. Nothing here is ever removed: of two texts for one video the newer wins, and
/// one device has that the other lacks is added. Files only: no model of the app is touched, so the
/// caller reloads what it keeps in memory when this says something changed.
public nonisolated enum AISync {
    /// Merge with the other devices' files in `folder`, write the stores in `directory`, and write this
    /// device's file. Blocking, for a background thread. True when this device's stores changed.
    @discardableResult
    public static func sync(directory: URL, folder: URL, device: String) -> Bool {
        let place = folder.appending(path: "ai")
        let remotes = SyncFolder.read(AIFile.self, in: place, except: device).filter { $0.format == 1 }

        var digests = VideoDigestStore.load(in: directory)
        var chapters = ChapterSummaryStore.load(in: directory)
        var insights = CommentInsightStore.entries(in: directory)
        let before = (digests, chapters, insights)

        for remote in remotes {
            digests.merge(remote.digests) { $0.made >= $1.made ? $0 : $1 }
            chapters.merge(remote.chapters) { $0.made >= $1.made ? $0 : $1 }
            insights.merge(remote.insights) { $0.made >= $1.made ? $0 : $1 }
        }

        let changed = before.0 != digests || before.1 != chapters || before.2 != insights
        if before.0 != digests { VideoDigestStore.save(digests, in: directory) }
        if before.1 != chapters { ChapterSummaryStore.save(chapters, in: directory) }
        if before.2 != insights { CommentInsightStore.replace(with: insights, in: directory) }

        let mine = AIFile(device: device, digests: digests, chapters: chapters, insights: insights)
        if !(digests.isEmpty && chapters.isEmpty && insights.isEmpty) { SyncFolder.write(mine, as: device, in: place) }
        return changed
    }
}

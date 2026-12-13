import KodaCore

/// What Koda keeps about videos, put together for export and for finding videos alike.
extension AppModel {
    /// One video's notes as Markdown; nil while there is nothing but the title: no summary, no
    /// chapter lines and no saved moments.
    func notes(for video: Video, chapters: [VideoChapter] = []) -> String? {
        let digest = digests.digests[video.id]
        let lines = chapterDigests.summaries(for: video, chapters: chapters)
        let moments = library.savedMoments.filter { $0.video.id == video.id }
        guard VideoNotes.hasNotes(digest: digest, chapterLines: lines, moments: moments) else { return nil }
        return VideoNotes.markdown(video, digest: digest, chapters: chapters, chapterLines: lines, moments: moments)
    }

    /// The notes of a list of videos on one subject; nil when none of them has any.
    func notes(topic: String, in videos: [Video]) -> String? {
        let entries = videos.compactMap { video -> (video: Video, digest: VideoDigest?, moments: [SavedMoment])? in
            let digest = digests.digests[video.id]
            let moments = library.savedMoments.filter { $0.video.id == video.id }
            return VideoNotes.hasNotes(digest: digest, chapterLines: nil, moments: moments) ? (video, digest, moments) : nil
        }
        return entries.isEmpty ? nil : VideoNotes.markdown(topic: topic, entries: entries)
    }

    /// Other kept videos that talk about what this one does, a passage from each.
    func relatedVideos(to video: Video) async -> [TranscriptIndex.Excerpt] {
        guard let directory = library.directory else { return [] }
        let text = video.title + " " + (digests.digests[video.id]?.summary ?? "")
        return await Task.detached(priority: .utility) {
            TranscriptIndex.related(to: video.id, about: text, in: directory)
        }.value
    }
}

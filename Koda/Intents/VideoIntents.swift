import AppIntents
import KodaCore

// Siri and Shortcuts for the videos Koda keeps: search them, and pick up where you left off.

struct SearchMyVideosIntent: AppIntent {
    static let title: LocalizedStringResource = "Search My Videos"
    static let description = IntentDescription("Finds videos Koda has read, by title, summary or words spoken in them, and says where.",
                                               categoryName: "Videos", searchKeywords: ["video", "transcript", "find", "said"])

    @Parameter(title: "Search For", requestValueDialog: "What would you like to find in your videos?")
    var query: String

    static var parameterSummary: some ParameterSummary { Summary("Search my videos for \(\.$query)") }

    @Dependency private var app: AppModel

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<String> {
        await app.readVideos.reload(library: app.library)
        let titles = VideoLibrarySearch.videos(matching: query, in: app.readVideos.videos, digests: app.digests.digests, limit: 5)
        let hits = await app.transcriptHits(for: query)
        var lines: [String] = []
        for hit in hits.prefix(5) {
            let when = hit.passages.first.map { " at \(VideoScrubber.format($0.start))" } ?? ""
            lines.append("\(hit.video.title)\(when)")
        }
        for video in titles where !hits.contains(where: { $0.video.id == video.id }) && lines.count < 5 {
            lines.append(video.title)
        }
        guard !lines.isEmpty else { return .result(value: "", dialog: "Nothing in your videos matches \(query).") }
        let text = lines.joined(separator: "\n")
        return .result(value: text, dialog: "Found \(lines.count == 1 ? "one video" : "\(lines.count) videos"): \(lines.joined(separator: "; ")).")
    }
}

struct ContinueWatchingIntent: AppIntent {
    static let title: LocalizedStringResource = "Continue Watching"
    static let description = IntentDescription("Opens the video you were watching, where you left off.", categoryName: "Videos")
    static let openAppWhenRun = true

    @Dependency private var app: AppModel

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let library = app.library
        guard let video = library.watched.first(where: { library.videoProgress[$0.id]?.resumeAt != nil }) else {
            return .result(dialog: "You have no video to pick up in Koda.")
        }
        app.play(video, at: library.videoProgress[video.id]?.resumeAt ?? 0)
        return .result(dialog: "Continuing \(video.title).")
    }
}

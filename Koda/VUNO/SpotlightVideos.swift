import CoreSpotlight
import KodaCore

/// Puts the videos Koda has read, and the moments saved from them, in Spotlight, so a search from
/// the Home Screen or the Mac finds what was said and a tap opens the video there. Only what the
/// transcript index and the saved moments already hold, on this device; nothing is fetched.
enum SpotlightVideos {
    private nonisolated static let videoDomain = "video.library"
    private nonisolated static let momentDomain = "video.moment"
    private nonisolated static let recordName = "Spotlight.json"
    /// Enough words of a transcript to find a video by what it says without filling the index.
    private nonisolated static let wordsKept = 6000

    /// What Spotlight has been given, so only what changed is sent again.
    private nonisolated struct Record: Codable {
        /// Each video, and whether its summary went with it.
        var videos: [String: Bool] = [:]
        /// Each moment, and the note it went with.
        var moments: [String: String] = [:]
    }

    /// Changes when Spotlight may need telling something.
    struct Key: Equatable {
        var directory: URL?
        var enabled: Bool
        var moments: [String]
        var summaries: Int

        @MainActor
        init(_ app: AppModel) {
            directory = app.library.directory
            enabled = app.settings.spotlightVideos
            moments = app.library.savedMoments.map { "\($0.id)\($0.note)" }
            summaries = app.digests.digests.count
        }
    }

    /// Brings Spotlight up to date a little after launch, then looks again now and then while Koda is open.
    @MainActor
    static func keep(_ app: AppModel) async {
        try? await Task.sleep(for: .seconds(20))
        while !Task.isCancelled {
            guard let directory = app.library.directory else { return }
            await sync(directory: directory, enabled: app.settings.spotlightVideos,
                       digests: app.digests.digests, moments: app.library.savedMoments)
            try? await Task.sleep(for: .seconds(300))
        }
    }

    /// Opens the video, or the moment, a Spotlight result stands for.
    @MainActor
    static func open(_ identifier: String, app: AppModel) {
        if identifier.hasPrefix("moment:"), let id = UUID(uuidString: String(identifier.dropFirst(7))),
           let moment = app.library.savedMoments.first(where: { $0.id == id }) {
            app.play(moment.video, at: moment.start)
        } else if identifier.hasPrefix("video:"), let directory = app.library.directory,
                  let video = TranscriptIndex.video(String(identifier.dropFirst(6)), in: directory) {
            app.videos.play(video)
            app.open(.video(video))
        }
    }

    // MARK: Sending

    private nonisolated static func sync(directory: URL, enabled: Bool, digests: [String: VideoDigest],
                                         moments: [SavedMoment]) async {
        await Task.detached(priority: .utility) {
            let index = CSSearchableIndex.default()
            let file = directory.appending(path: recordName)
            let saved = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Record.self, from: $0) }
            func store(_ record: Record) {
                if let data = try? JSONEncoder().encode(record) { try? data.write(to: file, options: .atomic) }
            }

            guard enabled else {
                // Switched off: take everything back out, once.
                guard saved != nil else { return }
                try? await index.deleteSearchableItems(withDomainIdentifiers: [videoDomain, momentDomain])
                try? FileManager.default.removeItem(at: file)
                return
            }
            var record = saved ?? Record()

            // Videos: the ones read with words, each again once its summary exists.
            let counts = TranscriptIndex.passageCounts(in: directory)
            let readable = Set(counts.filter { $0.value > 0 }.keys)
            let gone = record.videos.keys.filter { !readable.contains($0) }
            if !gone.isEmpty {
                try? await index.deleteSearchableItems(withIdentifiers: gone.map { "video:\($0)" })
                for id in gone { record.videos[id] = nil }
                store(record)
            }
            let due = readable.filter { id in
                guard let sent = record.videos[id] else { return true }
                return !sent && digests[id] != nil
            }
            for batch in Array(due).chunked(100) {
                if Task.isCancelled { return }
                var items: [CSSearchableItem] = []
                for id in batch {
                    guard let video = TranscriptIndex.video(id, in: directory),
                          let passages = TranscriptIndex.passages(of: id, in: directory) else { continue }
                    items.append(item(video, passages: passages, digest: digests[id]))
                }
                guard (try? await index.indexSearchableItems(items)) != nil else { return }
                for id in batch { record.videos[id] = digests[id] != nil }
                store(record)
            }

            // Moments: new ones, ones whose note changed, and none that were deleted.
            let current = Dictionary(uniqueKeysWithValues: moments.map { ($0.id.uuidString, $0) })
            let removed = record.moments.keys.filter { current[$0] == nil }
            if !removed.isEmpty {
                try? await index.deleteSearchableItems(withIdentifiers: removed.map { "moment:\($0)" })
                for id in removed { record.moments[id] = nil }
            }
            let fresh = current.values.filter { record.moments[$0.id.uuidString] != $0.note }
            if !fresh.isEmpty, (try? await index.indexSearchableItems(fresh.map(item))) != nil {
                for moment in fresh { record.moments[moment.id.uuidString] = moment.note }
            }
            store(record)
        }.value
    }

    private nonisolated static func item(_ video: Video, passages: [IndexedTranscript.Passage], digest: VideoDigest?) -> CSSearchableItem {
        let set = CSSearchableItemAttributeSet(contentType: .movie)
        set.title = video.title
        set.contentDescription = digest?.summary ?? String(passages.first?.text.prefix(160) ?? "")
        set.authorNames = video.channel.map { [$0.name] }
        set.keywords = [video.channel?.name, digest?.topic].compactMap { $0 }
        set.duration = video.duration.map { NSNumber(value: $0) }
        set.textContent = String(passages.map(\.text).joined(separator: " ").prefix(wordsKept))
        return searchable("video:\(video.id)", domain: videoDomain, set)
    }

    private nonisolated static func item(_ moment: SavedMoment) -> CSSearchableItem {
        let set = CSSearchableItemAttributeSet(contentType: .movie)
        set.title = moment.video.title
        set.contentDescription = "“\(moment.quote)” at \(clock(moment.start))" + (moment.note.isEmpty ? "" : "\n\(moment.note)")
        set.authorNames = moment.video.channel.map { [$0.name] }
        set.textContent = moment.quote + " " + moment.note
        return searchable("moment:\(moment.id.uuidString)", domain: momentDomain, set)
    }

    private nonisolated static func searchable(_ id: String, domain: String, _ set: CSSearchableItemAttributeSet) -> CSSearchableItem {
        let item = CSSearchableItem(uniqueIdentifier: id, domainIdentifier: domain, attributeSet: set)
        // Spotlight forgets an item after a month unless told otherwise.
        item.expirationDate = .distantFuture
        return item
    }

    private nonisolated static func clock(_ seconds: TimeInterval) -> String {
        let total = Int(seconds)
        let (h, m, s) = (total / 3600, total / 60 % 60, total % 60)
        return h > 0 ? "\(h):\(String(format: "%02d:%02d", m, s))" : "\(m):\(String(format: "%02d", s))"
    }
}

private extension Array {
    nonisolated func chunked(_ size: Int) -> [[Element]] {
        stride(from: 0, to: count, by: size).map { Array(self[$0 ..< Swift.min($0 + size, count)]) }
    }
}

import KodaCore
import SwiftUI

/// Reads the captions of the videos in watch history, Watch Later and Liked Videos, one at a time
/// and slowly, so they can be searched like the transcripts the listener opened. Opt-in; it
/// stands down for the day the moment YouTube asks it to slow down.
@MainActor
@Observable
final class TranscriptCrawler {
    enum State: Equatable {
        case off, gathering, reading
        /// Waiting until `Date`, for the reason given.
        case resting(until: Date, reason: Reason)
        case upToDate
    }

    /// Why it is resting: the day's share is read, or YouTube asked Koda to slow down.
    enum Reason: String {
        case dailyShare, slowDown
    }

    private(set) var state = State.off
    /// Videos read in this run, of those it set out to read.
    private(set) var done = 0
    private(set) var total = 0

    var isOn = UserDefaults.standard.bool(forKey: Keys.on) {
        didSet {
            defaults.set(isOn, forKey: Keys.on)
            if !isOn { stop() }
        }
    }

    /// Most videos read in a day, and the pause between two, in seconds.
    static let dailyShare = 300
    static let pause = 6.0...12.0
    /// Pages of a playlist walked (100 videos each).
    private static let playlistPages = 10

    private enum Keys {
        static let on = "koda.transcripts.crawl"
        static let day = "koda.transcripts.day"
        static let count = "koda.transcripts.count"
        static let restUntil = "koda.transcripts.restUntil"
        static let restReason = "koda.transcripts.restReason"
        static let restLeft = "koda.transcripts.restLeft"
    }

    private let defaults = UserDefaults.standard
    private var task: Task<Void, Never>?
    /// Wakes the crawler when a rest ends while Koda is open.
    private var wake: Task<Void, Never>?

    /// Starts reading if the listener turned it on, again from the top if it was reading. Called a
    /// little after launch, when the profile changes and when it's switched on.
    func resume(_ app: AppModel) {
        task?.cancel()
        task = nil
        wake?.cancel()
        wake = nil
        guard isOn, let directory = app.library.directory else { return }
        state = .gathering
        done = 0
        total = 0
        task = Task { [weak self, weak app] in
            guard let self, let app else { return }
            await run(app, directory: directory)
            task = nil
        }
    }

    /// The settings switch: turning it on starts reading at once.
    func switchBinding(_ app: AppModel) -> Binding<Bool> {
        Binding(get: { self.isOn }, set: { [self] on in
            isOn = on
            if on { resume(app) }
        })
    }

    func stop() {
        task?.cancel()
        task = nil
        wake?.cancel()
        wake = nil
        state = .off
    }

    private func run(_ app: AppModel, directory: URL) async {
        if let wait = restingUntil, wait > .now {
            state = .resting(until: wait, reason: restReason)
            scheduleWake(app, at: wait)
            return
        }
        let candidates = await gather(app)
        guard !Task.isCancelled else { return }
        let known = await Task.detached(priority: .utility) { TranscriptIndex.indexedIds(in: directory) }.value
        var pending = candidates.filter { !known.contains($0.id) }
        // What another device has read is taken as it is: no request to YouTube, and not counted in the day's.
        if !pending.isEmpty, let shared = await app.transcriptShareFolder() {
            let wanted = Set(pending.map(\.id))
            let device = app.sync.device
            let taken = await Task.detached(priority: .utility) {
                TranscriptShare.importShared(wanted, from: shared, except: device, into: directory)
            }.value
            pending.removeAll { taken.contains($0.id) }
        }
        total = pending.count
        state = pending.isEmpty ? .upToDate : .reading
        for video in pending {
            guard !Task.isCancelled else { return }
            guard readToday < Self.dailyShare else { return rest(.dailyShare, left: total - done, app: app) }
            do {
                let indexed = try await read(video, app: app)
                Task.detached(priority: .utility) { TranscriptIndex.save(indexed, in: directory) }
                count()
                done += 1
            } catch let error as MusicError where error == .rateLimited || error == .botCheck || error == .badResponse(429) {
                return rest(.slowDown, left: total - done, app: app)
            } catch let error as MusicError where error == .network {
                // Offline or timing out: no verdict on any video; try again next launch.
                state = .off
                return
            } catch is CancellationError {
                return
            } catch {
                // Removed, private or region-blocked: kept with no words so it isn't asked again.
                let empty = IndexedTranscript(video: video, passages: [])
                Task.detached(priority: .utility) { TranscriptIndex.save(empty, in: directory) }
                done += 1
            }
            try? await Task.sleep(for: .seconds(Double.random(in: Self.pause)))
        }
        if !Task.isCancelled { state = .upToDate }
    }

    /// One video's captions in the listener's language (a video with none comes back empty).
    private func read(_ video: Video, app: AppModel) async throws -> IndexedTranscript {
        let tracks = try await app.music.videoStream(video.id).captionTracks
        guard let track = CaptionTrack.preferred(in: tracks, languages: Locale.preferredLanguages) else {
            return IndexedTranscript(video: video, passages: [])
        }
        return IndexedTranscript(video: video, transcript: try await app.music.transcript(track))
    }

    /// History first, then the account's Watch Later and Liked Videos when signed in, then the
    /// history imported from Takeout, newest first.
    private func gather(_ app: AppModel) async -> [Video] {
        var videos = app.library.watched
        if app.roster.active.isSignedIn, !app.roster.active.isExpired {
            for id in ["WL", "LL"] {
                guard !Task.isCancelled, var page = try? await app.music.videoPlaylist(id).videos else { continue }
                videos += page.videos
                for _ in 1..<Self.playlistPages {
                    guard let token = page.continuation, let more = try? await app.music.moreVideos(token, from: .browse) else { break }
                    page = more
                    videos += more.videos
                }
            }
        }
        if let directory = app.library.directory {
            videos += await Task.detached(priority: .utility) { HistoryArchive.load(from: directory).entries.map(\.video) }.value
        }
        var seen = Set<String>()
        return videos.filter { seen.insert($0.id).inserted }
    }

    /// Rests for a day, remembering why and how many videos were still waiting.
    private func rest(_ reason: Reason, left: Int, app: AppModel) {
        let date = Self.tomorrow
        defaults.set(date.timeIntervalSince1970, forKey: Keys.restUntil)
        defaults.set(reason.rawValue, forKey: Keys.restReason)
        defaults.set(max(left, 0), forKey: Keys.restLeft)
        state = .resting(until: date, reason: reason)
        scheduleWake(app, at: date)
    }

    /// Starts reading again when the rest ends, if Koda is still open then.
    private func scheduleWake(_ app: AppModel, at date: Date) {
        wake?.cancel()
        wake = Task { [weak self, weak app] in
            try? await Task.sleep(for: .seconds(max(date.timeIntervalSinceNow, 0) + 1))
            guard !Task.isCancelled, let self, let app, isOn else { return }
            resume(app)
        }
    }

    private var restReason: Reason {
        defaults.string(forKey: Keys.restReason).flatMap(Reason.init) ?? .dailyShare
    }

    private var restingUntil: Date? {
        let time = defaults.double(forKey: Keys.restUntil)
        return time > 0 ? Date(timeIntervalSince1970: time) : nil
    }

    private static var tomorrow: Date {
        Calendar.current.date(byAdding: .day, value: 1, to: .now) ?? .now.addingTimeInterval(86_400)
    }

    private static var today: String { Date.now.formatted(.iso8601.year().month().day()) }

    private var readToday: Int { defaults.string(forKey: Keys.day) == Self.today ? defaults.integer(forKey: Keys.count) : 0 }

    private func count() {
        defaults.set(readToday + 1, forKey: Keys.count)
        defaults.set(Self.today, forKey: Keys.day)
    }

    /// What the settings row says under the switch.
    var summary: String {
        switch state {
        case .off: isOn ? "Starts when Koda opens." : "Off."
        case .gathering: "Looking at your videos…"
        case .reading: "Reading \(done + 1) of \(total)…"
        case .resting(let date, let reason): resting(until: date, reason: reason)
        case .upToDate: "Every video in your history and saved lists is searchable."
        }
    }
}

extension TranscriptCrawler {
    /// "Read 300 videos today. About 940 to go. Resting until tomorrow at 18:52."
    fileprivate func resting(until date: Date, reason: Reason) -> String {
        let when = Self.dayAndTime(date)
        let left = defaults.integer(forKey: Keys.restLeft)
        let togo = left > 0 ? " About \(left.formatted()) to go." : ""
        switch reason {
        case .dailyShare:
            return "Read \(Self.dailyShare) videos today.\(togo) Resting until \(when)."
        case .slowDown:
            return "YouTube asked Koda to slow down.\(togo) Resting until \(when)."
        }
    }

    /// "today at 18:52", "tomorrow at 18:52", or the date for anything further off.
    private static func dayAndTime(_ date: Date) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "today at \(time)" }
        if calendar.isDateInTomorrow(date) { return "tomorrow at \(time)" }
        return "\(date.formatted(.dateTime.weekday(.wide).day().month())) at \(time)"
    }
}

/// The switch for it, with where it stands.
struct TranscriptCrawlControls: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Toggle(isOn: app.transcriptCrawler.switchBinding(app)) {
            SettingLabel("Search Inside Saved Videos", systemImage: "text.magnifyingglass", tint: .orange)
        }
        if app.transcriptCrawler.isOn {
            Text(app.transcriptCrawler.summary).font(.footnote).foregroundStyle(.secondary)
        }
    }
}

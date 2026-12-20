import KodaCore
import SwiftUI

/// What the Apple TV app holds: the YouTube connection, a library of what was watched on this
/// Apple TV, and the transcripts and summaries made here.
///
/// tvOS has no folder an app can keep for good, so all of it lives in Caches and the system may
/// clear it when space runs low. Transcripts and summaries can be made again; the history here is
/// the part that is lost (it does not sync with the iPhone or Mac yet).
@MainActor
@Observable
final class TVModel {
    enum SummaryFailure: LocalizedError {
        case noProvider, noCaptions, empty

        var errorDescription: String? {
            switch self {
            case .noProvider: "Summaries need your own AI provider. Pair with your iPhone in Settings to bring its API key here."
            case .noCaptions: "This video has no captions to read."
            case .empty: "The model didn't write a summary for this video."
            }
        }
    }

    let music = YouTubeMusic()
    let library: Library
    let directory: URL
    /// What was written, by video id.
    private(set) var digests: [String: VideoDigest] = [:]
    /// The cloud providers with a key saved (the keys sync through iCloud Keychain).
    private(set) var savedProviders: [AIProvider] = []
    private(set) var models: [AIProvider: [String]] = [:]
    private(set) var modelFailure: String?
    private(set) var loadingModels = false

    var providerChoice: AIProvider? {
        didSet { defaults.set(providerChoice?.rawValue, forKey: "tv.provider") }
    }
    var detail: DigestDetail {
        didSet { defaults.set(detail.rawValue, forKey: "tv.detail") }
    }
    var skipsSponsors: Bool {
        didSet { defaults.set(skipsSponsors, forKey: "tv.skipsSponsors") }
    }
    private(set) var chosenModels: [AIProvider: String] = [:]

    @ObservationIgnored private let keys: AIKeyStore
    @ObservationIgnored private let cloud = AICloud()
    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private var streams: [String: VideoStream] = [:]
    @ObservationIgnored private var transcripts: [String: Transcript] = [:]

    init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let folder = caches.appendingPathComponent("Koda", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        directory = folder
        library = Library(directory: folder)
        library.deviceName = "Apple TV"
        keys = AIKeyStore(directory: folder)
        providerChoice = defaults.string(forKey: "tv.provider").flatMap(AIProvider.init(rawValue:))
        detail = defaults.string(forKey: "tv.detail").flatMap(DigestDetail.init(rawValue:)) ?? .standard
        skipsSponsors = defaults.object(forKey: "tv.skipsSponsors") as? Bool ?? true
        for provider in AIProvider.allCases where provider.isCloud {
            if let name = defaults.string(forKey: "tv.model." + provider.rawValue) { chosenModels[provider] = name }
        }
        refreshProviders()
        Task { digests = await Task.detached { VideoDigestStore.load(in: folder) }.value }
    }

    // MARK: Watching

    /// How far a video got, 0...1, when it was watched here far enough to show a bar.
    func fraction(of video: Video) -> Double? {
        guard let progress = library.videoProgress[video.id], progress.duration > 0, progress.position > 5 else { return nil }
        return min(1, progress.position / progress.duration)
    }

    /// Where a video starts again: nowhere near the start or the end.
    func resumePoint(of video: Video) -> TimeInterval? {
        guard let progress = library.videoProgress[video.id], progress.position > 30, progress.position < progress.duration - 30 else { return nil }
        return progress.position
    }

    func stream(for videoId: String) async throws -> VideoStream {
        if let kept = streams[videoId], kept.expiresAt.map({ $0.timeIntervalSinceNow > 600 }) ?? true { return kept }
        let stream = try await music.videoStream(videoId)
        streams[videoId] = stream
        return stream
    }

    // MARK: Paired iPhone

    /// What an iPhone handed over: its library is added to this one, its summaries are kept where this
    /// Apple TV has none newer, and its AI keys are saved. Nothing here is removed.
    @discardableResult
    func receive(_ bundle: PairingBundle) -> Bool {
        guard library.merge(pairedData: bundle.library) else { return false }
        digests = PairingBundle.merging(digests, with: bundle.digests)
        let folder = directory, kept = digests
        Task.detached { VideoDigestStore.save(kept, in: folder) }
        for (provider, key) in bundle.keys where provider.isCloud && !key.isEmpty { keys.save(key, for: provider) }
        for (provider, name) in bundle.models where chosenModels[provider] == nil && !name.isEmpty { chooseModel(name, for: provider) }
        refreshProviders()
        return true
    }

    // MARK: Transcripts

    /// The video's captions as a transcript, kept for searching and summarizing; nil when it has none.
    func transcript(of video: Video) async throws -> Transcript? {
        if let kept = transcripts[video.id] { return kept }
        let stream = try await stream(for: video.id)
        guard let track = CaptionTrack.preferred(in: stream.captionTracks, languages: Locale.preferredLanguages) else { return nil }
        let transcript = try await music.transcript(track)
        transcripts[video.id] = transcript
        let indexed = IndexedTranscript(video: video, transcript: transcript)
        let folder = directory
        Task.detached { TranscriptIndex.save(indexed, in: folder) }
        return transcript
    }

    // MARK: Summaries

    var activeProvider: AIProvider? {
        if let choice = providerChoice, savedProviders.contains(choice) { return choice }
        return savedProviders.first
    }

    func refreshProviders() {
        savedProviders = AIProvider.allCases.filter { $0.isCloud && keys.read($0) != .missing }
    }

    func chooseModel(_ name: String, for provider: AIProvider) {
        chosenModels[provider] = name
        defaults.set(name, forKey: "tv.model." + provider.rawValue)
    }

    func loadModels(for provider: AIProvider) async {
        guard case .found(let key) = keys.read(provider), !loadingModels else { return }
        loadingModels = true
        defer { loadingModels = false }
        do {
            models[provider] = try await cloud.models(provider, key: key)
            modelFailure = nil
        } catch is CancellationError {
        } catch {
            modelFailure = error.localizedDescription
        }
    }

    /// Writes the video's summary, topic and main points from its transcript and keeps them.
    func summarize(_ video: Video) async throws {
        guard let provider = activeProvider else { throw SummaryFailure.noProvider }
        guard case .found(let key) = keys.read(provider) else { throw AIError.missingKey(provider) }
        guard let model = chosenModels[provider], !model.isEmpty else { throw AIError.noModel(provider) }
        let reader = CloudReader(provider: provider, model: model, key: key, cloud: cloud)
        guard let transcript = try await transcript(of: video) else { throw SummaryFailure.noCaptions }
        let passages = transcript.paragraphs.map { IndexedTranscript.Passage(start: $0.start, text: $0.text) }
        let skipped = skipsSponsors ? await Self.sponsorTimes(of: video.id) : []
        guard let digest = try await VideoDigester.digest(of: video, passages: passages, reader: reader,
                                                          detail: detail, skipping: skipped) else { throw SummaryFailure.empty }
        digests[video.id] = digest
        let kept = digests
        let folder = directory
        await Task.detached { VideoDigestStore.save(kept, in: folder) }.value
    }

    /// The videos with a summary kept here.
    func summarizedVideos() async -> [Video] {
        let folder = directory
        let ids = Set(digests.keys)
        return await Task.detached {
            TranscriptIndex.kept(in: folder).map(\.video).filter { ids.contains($0.id) }
        }.value
    }

    private static func sponsorTimes(of videoId: String) async -> [ClosedRange<TimeInterval>] {
        let skipped: Set<SponsorSegment.Category> = [.sponsor, .selfpromo, .interaction]
        return await SponsorBlock.segments(for: videoId)
            .filter { skipped.contains($0.category) && $0.end >= $0.start }
            .map { $0.start...$0.end }
    }
}

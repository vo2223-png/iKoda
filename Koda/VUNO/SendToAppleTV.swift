#if os(iOS)
import KodaCore
import Network
import SwiftUI

/// Starts a video on an Apple TV this iPhone was paired with: finds it on the network by the name it
/// was paired under, and hands it a command sealed with the key the two share.
enum AppleTVSender {
    enum Failure: LocalizedError {
        case notFound(String), refused(String), unreachable(String)

        var errorDescription: String? {
            switch self {
            case .notFound(let name): "Couldn't find \(name). Open Koda on the Apple TV and keep it on screen, on the same Wi-Fi as this iPhone. Local Network must be allowed for Koda in Settings."
            case .refused(let name): "\(name) doesn't recognize this iPhone. Pair it again in Settings, Back Up and Restore, Pair Apple TV."
            case .unreachable(let name): "Couldn't reach \(name). Check that Koda is open on it, then try again."
            }
        }
    }

    static func send(_ command: TVLink.Command, to tv: PairedAppleTV) async throws {
        let endpoint = try await find(tv.name)
        let connection = NWConnection(to: endpoint, using: .tcp)
        defer { connection.cancel() }
        do {
            try await PairingChannel.connect(connection)
            try await PairingChannel.send(TVLink.seal(command, key: tv.key), on: connection)
            let reply = try await PairingChannel.receive(on: connection, limit: 16)
            guard reply == Data("ok".utf8) else { throw Failure.refused(tv.name) }
        } catch let failure as Failure {
            throw failure
        } catch {
            throw Failure.unreachable(tv.name)
        }
    }

    /// What an Apple TV did since the phone last heard, and when it said so by its own clock.
    typealias News = (profiles: [TVLink.ReturnedProfile], sent: Date)

    /// Hands an Apple TV its profiles again (none, to only ask), sealed with the key they share; nothing
    /// secret goes in it. The TV answers with what was done on it since `since`, if anything.
    static func update(_ bundle: PairingBundle, since: Date?, to tv: PairedAppleTV) async throws -> News? {
        let endpoint = try await find(tv.name, type: TVLink.updateServiceType)
        let connection = NWConnection(to: endpoint, using: .tcp)
        defer { connection.cancel() }
        do {
            try await PairingChannel.connect(connection)
            try await PairingChannel.send(TVLink.sealUpdate(bundle, key: tv.key, since: since), on: connection)
            let reply = try await PairingChannel.receive(on: connection, limit: 16)
            guard reply == Data("ok".utf8) else { throw Failure.refused(tv.name) }
            // A TV that has news sends it next; an older one just hangs up, which is no news.
            guard let sealed = try? await PairingChannel.receive(on: connection, limit: 32 * 1024 * 1024), !sealed.isEmpty else { return nil }
            return try? TVLink.openReturn(sealed, key: tv.key)
        } catch let failure as Failure {
            throw failure
        } catch {
            throw Failure.unreachable(tv.name)
        }
    }

    /// Looks for the Apple TV's listener for a few seconds.
    static func find(_ name: String, type: String = TVLink.serviceType) async throws -> NWEndpoint {
        let browser = NWBrowser(for: .bonjour(type: type, domain: nil), using: .tcp)
        let found = AsyncStream<NWEndpoint> { continuation in
            browser.browseResultsChangedHandler = { results, _ in
                for result in results {
                    if case let .service(service, _, _, _) = result.endpoint, service == name { continuation.yield(result.endpoint) }
                }
            }
            continuation.onTermination = { _ in browser.cancel() }
            browser.start(queue: .main)
        }
        return try await withThrowingTaskGroup(of: NWEndpoint?.self) { group in
            group.addTask { for await endpoint in found { return endpoint }; return nil }
            group.addTask { try await Task.sleep(for: .seconds(6)); return nil }
            defer { group.cancelAll() }
            guard let first = try await group.next(), let endpoint = first else { throw Failure.notFound(name) }
            return endpoint
        }
    }
}

extension AppModel {
    /// Brings each paired Apple TV up to date with the profiles it was given, and takes what was done on
    /// it, when it is on and reachable. Quietly: a TV that isn't there is tried again a few minutes later.
    /// The profiles go every quarter of an hour; between those the phone only asks what was done on the
    /// TV, every couple of minutes, which costs almost nothing.
    func updateAppleTVs() {
        guard settings.keepsAppleTVsUpToDate, !tvUpdating else { return }
        let now = Date()
        let defaults = UserDefaults.standard
        let due = pairedAppleTVs.filter { tv in
            guard tv.profiles?.isEmpty == false else { return false }
            return (defaults.object(forKey: Self.updateKey(tv)) as? Date ?? .distantPast) <= now
        }
        guard !due.isEmpty else { return }
        tvUpdating = true
        Task {
            defer { tvUpdating = false }
            for tv in due {
                var next = now.addingTimeInterval(5 * 60)
                let pushing = (defaults.object(forKey: Self.pushKey(tv)) as? Date ?? .distantPast) <= now
                var bundle = PairingBundle(profiles: [], keys: [:], models: [:])
                if pushing, let ids = tv.profiles, let paired = try? await pairedProfiles(Set(ids), withSignIn: []) { bundle.profiles = paired }
                if !pushing || !bundle.profiles.isEmpty {
                    do {
                        let news = try await AppleTVSender.update(bundle, since: defaults.object(forKey: Self.heardKey(tv)) as? Date, to: tv)
                        next = Date().addingTimeInterval(2 * 60)
                        if pushing { defaults.set(Date().addingTimeInterval(15 * 60), forKey: Self.pushKey(tv)) }
                        if let news {
                            await mergeAppleTVNews(news.profiles)
                            // A little earlier than it said, so something done while it was sealing isn't missed.
                            defaults.set(news.sent.addingTimeInterval(-5), forKey: Self.heardKey(tv))
                        }
                    } catch {}
                }
                defaults.set(next, forKey: Self.updateKey(tv))
            }
        }
    }

    /// Takes in what an Apple TV did: where videos were left, moments, summaries. It only adds; the
    /// profiles the TV has that this phone doesn't are left.
    private func mergeAppleTVNews(_ news: [TVLink.ReturnedProfile]) async {
        for item in news where roster.profile(item.id) != nil {
            let isActive = item.id == roster.activeID
            let folder = isActive ? (library.directory ?? roster.folder(for: item.id)) : roster.folder(for: item.id)
            if let data = item.library {
                if isActive { library.merge(pairedData: data) } else { Library(directory: folder).merge(pairedData: data) }
            }
            guard !item.digests.isEmpty else { continue }
            let written = item.digests
            await Task.detached(priority: .utility) {
                VideoDigestStore.save(PairingBundle.merging(VideoDigestStore.load(in: folder), with: written), in: folder)
            }.value
            if isActive, !digests.isRunning, !chapterDigests.isRunning { await digests.load(folder) }
        }
    }

    private static func updateKey(_ tv: PairedAppleTV) -> String { "koda.tv.nextUpdate." + tv.name }
    private static func pushKey(_ tv: PairedAppleTV) -> String { "koda.tv.nextPush." + tv.name }
    private static func heardKey(_ tv: PairedAppleTV) -> String { "koda.tv.heard." + tv.name }

    /// Starts a video on a paired Apple TV: where it was left, or where it is now if it's the one playing.
    func playOnAppleTV(_ video: Video, on tv: PairedAppleTV) {
        let playing = videos.current?.id == video.id
        let start = playing ? videos.time : (videos.resumePosition?(video.id) ?? 0)
        // The choice goes with it, or a video kept out here would be filed on the TV and come back.
        let keptOut: Bool? = playing ? videos.keepsOutOfHistory : (recordsInHistory(video) ? nil : true)
        Task {
            do {
                try await AppleTVSender.send(TVLink.Command(video: video, start: start, keptOut: keptOut), to: tv)
                if playing { videos.pause() }
                tvSends += 1
            } catch {
                tvError = error.localizedDescription
            }
        }
    }
}

/// "Play on Apple TV" in a video's menu, and as a capsule on the watch page: one tap with one Apple
/// TV paired, a choice with several, and instructions with none.
struct PlayOnAppleTVMenu: View {
    enum Style { case menuItem, capsule }

    let video: Video
    var style = Style.menuItem
    @Environment(AppModel.self) private var app

    var body: some View {
        let tvs = app.pairedAppleTVs
        switch style {
        case .menuItem:
            if tvs.count == 1, let tv = tvs.first {
                Button("Add to TV Queue", systemImage: "text.append") { app.queueOnAppleTV(video, on: tv) }
                Button("Apple TV Remote", systemImage: "av.remote") { app.remoteTV = tv }
            } else if tvs.count > 1 {
                Menu("Add to TV Queue", systemImage: "text.append") {
                    ForEach(tvs) { tv in Button(tv.name) { app.queueOnAppleTV(video, on: tv) } }
                }
                Menu("Apple TV Remote", systemImage: "av.remote") {
                    ForEach(tvs) { tv in Button(tv.name) { app.remoteTV = tv } }
                }
            }
            if tvs.count > 1 {
                Menu("Play on Apple TV", systemImage: "appletv") {
                    ForEach(tvs) { tv in Button(tv.name) { app.playOnAppleTV(video, on: tv) } }
                }
            } else {
                Button("Play on Apple TV", systemImage: "appletv") { choose(tvs.first) }
            }
        case .capsule:
            if tvs.count > 1 {
                Menu {
                    ForEach(tvs) { tv in Button(tv.name) { app.playOnAppleTV(video, on: tv) } }
                } label: { label }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: .capsule)
            } else {
                Button { choose(tvs.first) } label: { label }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: .capsule)
            }
        }
    }

    private var label: some View {
        Label("Apple TV", systemImage: "appletv")
            .font(.scaled(.subheadline).weight(.semibold))
            .padding(.horizontal, 14)
            .frame(height: 36)
            .contentShape(.capsule)
    }

    private func choose(_ tv: PairedAppleTV?) {
        if let tv {
            app.playOnAppleTV(video, on: tv)
        } else {
            app.tvError = "Pair your Apple TV first: Settings, Back Up and Restore, Pair Apple TV. If you paired it before this update, pair it again."
        }
    }
}
#endif

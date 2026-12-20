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

    /// Looks for the Apple TV's listener for a few seconds.
    private static func find(_ name: String) async throws -> NWEndpoint {
        let browser = NWBrowser(for: .bonjour(type: TVLink.serviceType, domain: nil), using: .tcp)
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
    /// Starts a video on a paired Apple TV: where it was left, or where it is now if it's the one playing.
    func playOnAppleTV(_ video: Video, on tv: PairedAppleTV) {
        let playing = videos.current?.id == video.id
        let start = playing ? videos.time : (videos.resumePosition?(video.id) ?? 0)
        Task {
            do {
                try await AppleTVSender.send(TVLink.Command(video: video, start: start), to: tv)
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

#if os(iOS)
import KodaCore
import Network
import SwiftUI

extension AppleTVSender {
    /// Where an Apple TV's remote listener is; looked for once and then asked directly.
    static func remoteEndpoint(of tv: PairedAppleTV) async throws -> NWEndpoint {
        try await find(tv.name, type: TVLink.remoteServiceType)
    }

    static func remote(_ action: TVLink.RemoteAction, to tv: PairedAppleTV, at endpoint: NWEndpoint) async throws -> TVLink.RemoteStatus {
        let connection = NWConnection(to: endpoint, using: .tcp)
        defer { connection.cancel() }
        // A TV that has left the network never answers; the wait ends here.
        let patience = Task { try await Task.sleep(for: .seconds(8)); connection.cancel() }
        defer { patience.cancel() }
        do {
            try await PairingChannel.connect(connection)
            try await PairingChannel.send(TVLink.sealRemote(action, key: tv.key), on: connection)
            return try TVLink.openStatus(await PairingChannel.receive(on: connection, limit: TVLink.largestMessage), key: tv.key)
        } catch {
            throw Failure.unreachable(tv.name)
        }
    }
}

extension AppModel {
    /// Lines a video up on a paired Apple TV.
    func queueOnAppleTV(_ video: Video, on tv: PairedAppleTV) {
        Task {
            do {
                let endpoint = try await AppleTVSender.remoteEndpoint(of: tv)
                let status = try await AppleTVSender.remote(.enqueue(video), to: tv, at: endpoint)
                if status.isLocked {
                    tvError = "\(tv.name) is waiting for a profile's PIN. Enter it on the Apple TV first."
                } else {
                    tvSends += 1
                }
            } catch {
                tvError = error.localizedDescription
            }
        }
    }
}

/// What is on an Apple TV, and the controls for it: playing, skipping, speed, the queue, and typing
/// its search from here.
struct AppleTVRemoteView: View {
    let tv: PairedAppleTV
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var endpoint: NWEndpoint?
    @State private var status: TVLink.RemoteStatus?
    @State private var failure: String?
    @State private var words = ""

    var body: some View {
        NavigationStack {
            List {
                if let status {
                    if status.isLocked {
                        Text("Enter the profile's PIN on the Apple TV to use the remote.").foregroundStyle(.secondary)
                    } else {
                        nowPlaying(status)
                        queue(status)
                        Section("Search on the Apple TV") {
                            TextField("Videos, channels and playlists", text: $words)
                                .submitLabel(.search)
                                .onSubmit { send(.search(words)) }
                        }
                    }
                } else if let failure {
                    Text(failure).foregroundStyle(.secondary)
                    Button("Try Again") { Task { await connect() } }
                } else {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Looking for \(tv.name)…").foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle(tv.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
        // Asked again every couple of seconds while the sheet is up and the app is in front.
        .task(id: scenePhase == .active) {
            guard scenePhase == .active else { return }
            await connect()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                if !Task.isCancelled, endpoint != nil { await ask(.status) }
            }
        }
    }

    @ViewBuilder private func nowPlaying(_ status: TVLink.RemoteStatus) -> some View {
        Section {
            if let video = status.playing {
                VStack(spacing: 14) {
                    Text(video.title).font(.scaled(.headline)).lineLimit(2).multilineTextAlignment(.center)
                    if status.duration > 0 {
                        ProgressView(value: min(status.time, status.duration), total: status.duration)
                        HStack {
                            Text(Duration.seconds(status.time).formatted(.time(pattern: status.duration >= 3600 ? .hourMinuteSecond : .minuteSecond)))
                            Spacer()
                            Text(Duration.seconds(status.duration).formatted(.time(pattern: status.duration >= 3600 ? .hourMinuteSecond : .minuteSecond)))
                        }
                        .font(.scaled(.caption)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    HStack(spacing: 40) {
                        Button("Back 10 Seconds", systemImage: "gobackward.10") { send(.skip(-10)) }
                        Button(status.isPlaying ? "Pause" : "Play", systemImage: status.isPlaying ? "pause.fill" : "play.fill") { send(.togglePlayback) }
                            .font(.largeTitle)
                        Button("Forward 10 Seconds", systemImage: "goforward.10") { send(.skip(10)) }
                    }
                    .labelStyle(.iconOnly)
                    .font(.title)
                    .buttonStyle(.borderless)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                Picker("Speed", selection: Binding(get: { status.speed }, set: { send(.speed($0)) })) {
                    ForEach([0.5, 0.75, 1, 1.25, 1.5, 1.75, 2] as [Float], id: \.self) { Text("\($0.formatted())×").tag($0) }
                }
            } else {
                Text("Nothing is playing. Add a video to the TV queue from its menu and it starts at once.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private func queue(_ status: TVLink.RemoteStatus) -> some View {
        if !status.queue.isEmpty {
            Section("TV Queue") {
                ForEach(status.queue) { video in
                    Text(video.title).lineLimit(2)
                        .swipeActions { Button("Remove", role: .destructive) { send(.remove(videoID: video.id)) } }
                }
                Button("Play Next Now", systemImage: "forward.end") { send(.next) }
            }
        }
    }

    private func connect() async {
        failure = nil
        do {
            endpoint = try await AppleTVSender.remoteEndpoint(of: tv)
            await ask(.status)
        } catch {
            failure = error.localizedDescription
        }
    }

    private func ask(_ action: TVLink.RemoteAction) async {
        guard let endpoint else { return }
        do {
            status = try await AppleTVSender.remote(action, to: tv, at: endpoint)
        } catch {
            guard !Task.isCancelled else { return }
            self.endpoint = nil
            status = nil
            failure = error.localizedDescription
        }
    }

    private func send(_ action: TVLink.RemoteAction) { Task { await ask(action) } }
}
#endif

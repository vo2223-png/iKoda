#if os(iOS)
import KodaCore
import Network
import SwiftUI

/// Finds an Apple TV on the same network that is waiting to be paired, shows a code to compare with its
/// screen, and, once that is confirmed, hands it the library, the summaries and the AI keys. Never
/// the YouTube sign-in.
@MainActor
@Observable
final class AppleTVPairer {
    enum Stage: Equatable {
        case searching
        case connecting(String)
        /// The TV's name and the code to compare with its screen.
        case confirm(String, String)
        case sending
        case done(String)
        case failed(String)
    }

    struct Found: Identifiable, Equatable {
        let name: String
        let endpoint: NWEndpoint
        var id: String { name }
    }

    private(set) var stage = Stage.searching
    private(set) var found: [Found] = []
    @ObservationIgnored private var browser: NWBrowser?
    @ObservationIgnored private var connection: NWConnection?
    @ObservationIgnored private var session: PairingCrypto.Session?
    @ObservationIgnored private var tvName = ""
    @ObservationIgnored private var working: Task<Void, Never>?

    func start() {
        stop()
        stage = .searching
        let browser = NWBrowser(for: .bonjour(type: PairingChannel.serviceType, domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            let list = results.compactMap { result -> Found? in
                if case let .service(name, _, _, _) = result.endpoint { return Found(name: name, endpoint: result.endpoint) }
                return nil
            }.sorted { $0.name < $1.name }
            Task { @MainActor in self?.found = list }
        }
        browser.stateUpdateHandler = { [weak self] state in
            if case .failed = state { Task { @MainActor in self?.stage = .failed("Koda can't look for Apple TVs. Allow Local Network for Koda in Settings.") } }
            // The system holds the browse until the person answers the Local Network question.
            if case .waiting = state { Task { @MainActor in self?.stage = .failed("Koda can't look for Apple TVs. Allow Local Network for Koda in Settings.") } }
        }
        browser.start(queue: .main)
        self.browser = browser
    }

    func stop() {
        working?.cancel()
        connection?.cancel()
        browser?.cancel()
        working = nil
        connection = nil
        browser = nil
        session = nil
    }

    func connect(to tv: Found) {
        browser?.cancel()
        browser = nil
        tvName = tv.name
        stage = .connecting(tv.name)
        let connection = NWConnection(to: tv.endpoint, using: .tcp)
        self.connection = connection
        working = Task {
            do {
                try await PairingChannel.connect(connection)
                let theirs = try await PairingChannel.receive(on: connection)
                let crypto = PairingCrypto()
                try await PairingChannel.send(crypto.publicKey, on: connection)
                let session = try crypto.session(with: theirs, initiator: true)
                self.session = session
                stage = .confirm(tv.name, session.code)
            } catch is CancellationError {
            } catch {
                fail("Couldn't reach \(tv.name). Open Pair with iPhone on the Apple TV and try again.")
            }
        }
    }

    /// The code is the same on both screens: send what the Apple TV is to have.
    func send(app: AppModel) {
        guard let session, let connection else { return }
        stage = .sending
        let name = tvName
        working = Task {
            do {
                let directory = app.library.directory
                let digests = await Task.detached { directory.map { VideoDigestStore.load(in: $0) } ?? [:] }.value
                guard let library = app.library.pairingData(device: "iPhone") else { throw PairingCrypto.Failure.cannotOpen }
                var models: [AIProvider: String] = [:]
                for provider in AIProvider.allCases where provider.isCloud {
                    let chosen = app.settings.aiModel(for: provider)
                    if !chosen.isEmpty { models[provider] = chosen }
                }
                let bundle = PairingBundle(library: library, digests: digests, keys: app.ai.exportKeys(), models: models)
                let sealed = try session.seal(JSONEncoder().encode(bundle))
                try await PairingChannel.send(sealed, on: connection)
                let ack = try session.open(await PairingChannel.receive(on: connection))
                guard ack == Data("ok".utf8) else { throw PairingCrypto.Failure.cannotOpen }
                stage = .done(name)
                connection.cancel()
                self.connection = nil
            } catch is CancellationError {
            } catch {
                fail("It didn't reach \(name). Check the code on the Apple TV and try again.")
            }
        }
    }

    private func fail(_ message: String) {
        connection?.cancel()
        connection = nil
        session = nil
        stage = .failed(message)
    }
}

struct PairAppleTVView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var pairer = AppleTVPairer()

    var body: some View {
        List {
            switch pairer.stage {
            case .searching:
                Section {
                    if pairer.found.isEmpty {
                        HStack(spacing: 12) {
                            ProgressView()
                            Text("Looking for an Apple TV…")
                        }
                    }
                    ForEach(pairer.found) { tv in
                        Button { pairer.connect(to: tv) } label: {
                            Label(tv.name, systemImage: "appletv")
                        }
                    }
                } footer: {
                    Text("On the Apple TV, open Koda, then Settings, then Pair with iPhone. Both need to be on the same Wi-Fi.")
                }
            case .connecting(let name):
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Connecting to \(name)…")
                }
            case .confirm(let name, let code):
                Section {
                    Text(code.prefix(3) + " " + code.suffix(3))
                        .font(.system(size: 54, weight: .semibold, design: .rounded)).monospacedDigit()
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                    Button("It's the Same Code") { pairer.send(app: app) }
                        .fontWeight(.semibold)
                } header: {
                    Text("Is this the code on \(name)?")
                } footer: {
                    Text("If it isn't, or you don't see one, tap Cancel. This copies your library, summaries and AI keys to the Apple TV. Your YouTube sign-in is never sent.")
                }
            case .sending:
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Sending…")
                }
            case .done(let name):
                Section {
                    Label("Paired with \(name)", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                } footer: {
                    Text("Your library, summaries and AI keys are on the Apple TV. Pair again any time to bring over what's new.")
                }
            case .failed(let message):
                Section {
                    Text(message)
                    Button("Try Again") { pairer.start() }
                }
            }
        }
        .navigationTitle("Pair Apple TV")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                if case .done = pairer.stage { EmptyView() } else { Button("Cancel") { dismiss() } }
            }
            ToolbarItem(placement: .confirmationAction) {
                if case .done = pairer.stage { Button("Done") { dismiss() } }
            }
        }
        .task { pairer.start() }
        .onDisappear { pairer.stop() }
    }
}
#endif

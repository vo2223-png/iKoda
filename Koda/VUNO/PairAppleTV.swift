#if os(iOS)
import KodaCore
import Network
import SwiftUI

/// Finds an Apple TV on the same network that is waiting to be paired, shows a code to compare with its
/// screen, and, once that is confirmed and the listener has chosen what it gets, hands it those profiles'
/// libraries and summaries and the AI keys. A profile's YouTube sign-in goes only if it was turned on for
/// that profile.
@MainActor
@Observable
final class AppleTVPairer {
    enum Stage: Equatable {
        case searching
        case connecting(String)
        /// The TV's name and the code to compare with its screen.
        case confirm(String, String)
        /// The code matched: which profiles the TV is to get, and with or without their sign-ins.
        case choose(String)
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

    /// The code is the same on both screens: on to choosing what the Apple TV is to have.
    func codeMatches() {
        guard session != nil else { return }
        stage = .choose(tvName)
    }

    /// Send the chosen profiles, each with its sign-in only if `withSignIn` holds it.
    func send(app: AppModel, profiles: Set<UUID>, withSignIn: Set<UUID>) {
        guard let session, let connection, !profiles.isEmpty else { return }
        stage = .sending
        let name = tvName
        working = Task {
            do {
                let paired = try await app.pairedProfiles(profiles, withSignIn: withSignIn, withArchive: true)
                var models: [AIProvider: String] = [:]
                for provider in AIProvider.allCases where provider.isCloud {
                    let chosen = app.settings.aiModel(for: provider)
                    if !chosen.isEmpty { models[provider] = chosen }
                }
                // The secret this pairing makes lets this iPhone start videos on the TV later.
                let link = TVLink.makeKey()
                let bundle = PairingBundle(profiles: paired, keys: app.ai.exportKeys(), models: models, link: link)
                let sealed = try session.seal(JSONEncoder().encode(bundle))
                try await PairingChannel.send(sealed, on: connection)
                let ack = try session.open(await PairingChannel.receive(on: connection))
                guard ack == Data("ok".utf8) else { throw PairingCrypto.Failure.cannotOpen }
                app.pairedAppleTVs = app.pairedAppleTVs.adding(PairedAppleTV(name: name, key: link, profiles: Array(profiles)))
                PairedAppleTV.save(app.pairedAppleTVs)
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

extension AppModel {
    /// These profiles as an Apple TV takes them: each with its library and summaries, and its YouTube
    /// sign-in only where `withSignIn` holds it, and the history imported from YouTube if asked.
    func pairedProfiles(_ ids: Set<UUID>, withSignIn: Set<UUID>, withArchive: Bool = false) async throws -> [PairedProfile] {
        var paired: [PairedProfile] = []
        for profile in roster.profiles where ids.contains(profile.id) {
            let folder = roster.folder(for: profile.id)
            let digests = await Task.detached { VideoDigestStore.load(in: folder) }.value
            // The active profile's library is the live one; the others are read from their folders.
            let source = profile.id == roster.activeID ? library : Library(directory: folder)
            guard let data = source.pairingData(device: "iPhone") else { throw PairingCrypto.Failure.cannotOpen }
            var cookies: YouTubeCookies?
            if withSignIn.contains(profile.id), profile.isSignedIn, !profile.isExpired, case .found(let found) = keychain.read(profile.id) {
                cookies = found
            }
            let archive = withArchive ? await Task.detached { HistoryArchive.load(from: folder) }.value : nil
            paired.append(PairedProfile(profile: profile, library: data, digests: digests, cookies: cookies,
                                        archive: archive?.entries.isEmpty == false ? archive : nil))
        }
        return paired
    }
}

struct PairAppleTVView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var pairer = AppleTVPairer()
    @State private var selected: Set<UUID> = []
    @State private var withSignIn: Set<UUID> = []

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
                    Button("It's the Same Code") { pairer.codeMatches() }
                        .fontWeight(.semibold)
                } header: {
                    Text("Is this the code on \(name)?")
                } footer: {
                    Text("If it isn't, or you don't see one, tap Cancel. Nothing has been sent yet.")
                }
            case .choose(let name):
                Section {
                    ForEach(app.roster.profiles) { profile in
                        profileRow(profile)
                    }
                } header: {
                    Text("What should \(name) get?")
                } footer: {
                    Text("Each profile's library and summaries, and your AI keys, go over your Wi-Fi, encrypted. A YouTube sign-in lets the Apple TV act as that account (Subscriptions, Watch Later, playlists) until you sign out of it here; it is sent only where you turn it on.")
                }
                Section {
                    Button("Send to \(name)") { pairer.send(app: app, profiles: selected, withSignIn: withSignIn.intersection(selected)) }
                        .fontWeight(.semibold)
                        .disabled(selected.isEmpty)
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
                    Text("The profiles you chose are on the Apple TV, and a video's menu now has Play on Apple TV. Pair again any time to bring over what's new.")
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
        .task {
            if selected.isEmpty { selected = Set(app.roster.profiles.map(\.id)) }
            pairer.start()
        }
        .onDisappear { pairer.stop() }
    }

    private func profileRow(_ profile: KodaProfile) -> some View {
        let on = Binding(get: { selected.contains(profile.id) }, set: { isOn in
            if isOn { selected.insert(profile.id) } else { selected.remove(profile.id); withSignIn.remove(profile.id) }
        })
        let signIn = Binding(get: { withSignIn.contains(profile.id) }, set: { isOn in
            if isOn { withSignIn.insert(profile.id) } else { withSignIn.remove(profile.id) }
        })
        return VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: on) {
                HStack(spacing: 12) {
                    ProfileAvatar(profile: profile, size: 34, showsAlert: false)
                    Text(profile.displayName)
                }
            }
            if profile.isSignedIn {
                Toggle("Send YouTube sign-in", isOn: signIn)
                    .disabled(!on.wrappedValue || profile.isExpired)
                    .padding(.leading, 46)
                if profile.isExpired {
                    Text("This account needs signing in again first.")
                        .font(.footnote).foregroundStyle(.secondary).padding(.leading, 46)
                }
            }
        }
    }
}
#endif

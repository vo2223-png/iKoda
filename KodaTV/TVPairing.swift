import KodaCore
import Network
import SwiftUI
import UIKit

/// Waits for an iPhone on the same network, and takes its library, summaries and AI keys when the
/// code on both screens is the same. Nothing is applied until it is confirmed here, so a stranger
/// who connects first cannot put anything on this Apple TV.
@MainActor
@Observable
final class TVPairing {
    enum Stage: Equatable {
        case idle
        case waiting
        /// The code to compare with the iPhone's.
        case confirm(String)
        case done
        case failed(String)
    }

    private(set) var stage = Stage.idle
    private let model: TVModel
    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var connection: NWConnection?
    @ObservationIgnored private var session: PairingCrypto.Session?
    /// What the iPhone sent, held until the code is confirmed here.
    @ObservationIgnored private var sealed: Data?
    @ObservationIgnored private var confirmed = false
    @ObservationIgnored private var talking: Task<Void, Never>?

    init(model: TVModel) { self.model = model }

    func start() {
        stop()
        do {
            let listener = try NWListener(using: .tcp)
            listener.service = NWListener.Service(name: UIDevice.current.name, type: PairingChannel.serviceType)
            listener.newConnectionHandler = { [weak self] connection in
                Task { @MainActor in self?.accept(connection) }
            }
            listener.stateUpdateHandler = { [weak self] state in
                if case .failed = state { Task { @MainActor in self?.stage = .failed("This Apple TV can't be found on the network right now.") } }
            }
            listener.start(queue: .main)
            self.listener = listener
            stage = .waiting
        } catch {
            stage = .failed("This Apple TV can't be found on the network right now.")
        }
    }

    func stop() {
        talking?.cancel()
        connection?.cancel()
        listener?.cancel()
        talking = nil
        connection = nil
        listener = nil
        session = nil
        sealed = nil
        confirmed = false
        stage = .idle
    }

    /// The code on the iPhone is the same.
    func confirm() {
        confirmed = true
        Task { await applyIfReady() }
    }

    /// The codes differ, or this is not the iPhone that was meant: drop it and wait for another.
    func reject() {
        let wasListening = listener != nil
        talking?.cancel()
        connection?.cancel()
        connection = nil
        session = nil
        sealed = nil
        confirmed = false
        stage = wasListening ? .waiting : .idle
    }

    private func accept(_ new: NWConnection) {
        guard connection == nil else { new.cancel(); return }
        connection = new
        talking = Task { await talk(on: new) }
    }

    private func talk(on connection: NWConnection) async {
        do {
            try await PairingChannel.connect(connection)
            let crypto = PairingCrypto()
            try await PairingChannel.send(crypto.publicKey, on: connection)
            let peer = try await PairingChannel.receive(on: connection)
            let session = try crypto.session(with: peer, initiator: false)
            self.session = session
            stage = .confirm(session.code)
            sealed = try await PairingChannel.receive(on: connection)
            await applyIfReady()
        } catch is CancellationError {
        } catch {
            guard self.connection === connection else { return }
            fail("The iPhone stopped before it finished. Try again.")
        }
    }

    private func applyIfReady() async {
        guard confirmed, let sealed, let session, let connection else { return }
        self.sealed = nil
        do {
            let plain = try session.open(sealed)
            let bundle = try JSONDecoder().decode(PairingBundle.self, from: plain)
            guard model.receive(bundle) else { throw PairingCrypto.Failure.cannotOpen }
            try? await PairingChannel.send(session.seal(Data("ok".utf8)), on: connection)
            stage = .done
            connection.cancel()
            listener?.cancel()
            listener = nil
            self.connection = nil
        } catch {
            fail("What the iPhone sent couldn't be read. Try again.")
        }
    }

    private func fail(_ message: String) {
        connection?.cancel()
        connection = nil
        session = nil
        sealed = nil
        confirmed = false
        stage = .failed(message)
    }
}

/// The page in Settings that pairs this Apple TV with an iPhone.
struct TVPairView: View {
    @Environment(TVModel.self) private var model
    @State private var pairing: TVPairing?

    var body: some View {
        VStack(alignment: .leading, spacing: 36) {
            if let pairing { content(pairing) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(80)
        .navigationTitle("Pair with iPhone")
        .task {
            let pairing = TVPairing(model: model)
            self.pairing = pairing
            pairing.start()
        }
        .onDisappear { pairing?.stop() }
    }

    @ViewBuilder private func content(_ pairing: TVPairing) -> some View {
        switch pairing.stage {
        case .idle, .waiting:
            Text("On your iPhone, open Koda, then Settings, Back Up and Restore, and choose Pair Apple TV. Pick this Apple TV in the list.")
                .font(.tv(.title3))
            ProgressView()
        case .confirm(let code):
            Text("Is this the same code as on your iPhone?").font(.tv(.title3))
            Text(code.prefix(3) + " " + code.suffix(3))
                .font(.system(size: 120, weight: .semibold, design: .rounded)).monospacedDigit()
            HStack(spacing: 30) {
                Button("It Matches") { pairing.confirm() }
                Button("It Doesn't", role: .cancel) { pairing.reject() }
            }
            Text("It copies the profiles you chose on your iPhone, with their libraries, summaries and AI keys, to this Apple TV. A YouTube sign-in comes only if you turned it on there.")
                .font(.tv(.callout)).foregroundStyle(.secondary)
        case .done:
            Label("Paired. Your library is on this Apple TV.", systemImage: "checkmark.circle.fill").font(.tv(.title3))
            Text("The profiles you chose, with their history, saved moments, summaries and AI keys, were added. Pair again any time to bring over what's new.")
                .foregroundStyle(.secondary)
        case .failed(let message):
            Text(message).font(.tv(.title3))
            Button("Try Again") { pairing.start() }
        }
    }
}

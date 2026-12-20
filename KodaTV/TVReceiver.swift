import KodaCore
import Network
import UIKit

/// Listens, while the app is on screen, for an iPhone that was paired with this Apple TV to say "play
/// this video". Nothing starts unless the command is sealed with a key made when they were paired, so
/// another device on the network can't put a video on the screen.
@MainActor
final class TVReceiver {
    private let model: TVModel
    private var listener: NWListener?
    private var isActive = false

    init(model: TVModel) { self.model = model }

    /// Starts or stops listening to match the app being on screen and there being a phone to listen for.
    func refresh(active: Bool) {
        isActive = active
        if active, !model.links.isEmpty {
            start()
        } else {
            stop()
        }
    }

    private func start() {
        guard listener == nil else { return }
        do {
            let listener = try NWListener(using: .tcp)
            listener.service = NWListener.Service(name: UIDevice.current.name, type: TVLink.serviceType)
            listener.newConnectionHandler = { [weak self] connection in
                Task { @MainActor in await self?.handle(connection) }
            }
            listener.stateUpdateHandler = { [weak self] state in
                // A listener that failed is dropped, so the next time the app is on screen starts a new one.
                if case .failed = state { Task { @MainActor in self?.listener = nil } }
            }
            listener.start(queue: .main)
            self.listener = listener
        } catch {
            listener = nil
        }
    }

    private func stop() {
        listener?.cancel()
        listener = nil
    }

    private func handle(_ connection: NWConnection) async {
        // A phone that connects and says nothing is let go after a few seconds.
        let patience = Task { try await Task.sleep(for: .seconds(10)); connection.cancel() }
        defer { patience.cancel(); connection.cancel() }
        do {
            try await PairingChannel.connect(connection)
            let sealed = try await PairingChannel.receive(on: connection, limit: TVLink.largestMessage)
            do {
                let command = try TVLink.open(sealed, keys: model.links)
                model.play(command.video, from: command.start)
                try await PairingChannel.send(Data("ok".utf8), on: connection)
            } catch {
                try? await PairingChannel.send(Data("no".utf8), on: connection)
            }
        } catch {}
    }
}

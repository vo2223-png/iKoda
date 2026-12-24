import KodaCore
import Network
import UIKit

/// Listens, while the app is on screen, for an iPhone that was paired with this Apple TV to say "play
/// this video". Nothing starts unless the command is sealed with a key made when they were paired, so
/// another device on the network can't put a video on the screen.
@MainActor
final class TVReceiver {
    private let model: TVModel
    private var listeners: [NWListener] = []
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

    /// One listener for "play this video", one for an update of the profiles, one for the remote.
    private func start() {
        guard listeners.isEmpty else { return }
        for type in [TVLink.serviceType, TVLink.updateServiceType, TVLink.remoteServiceType] {
            guard let listener = try? NWListener(using: .tcp) else { continue }
            listener.service = NWListener.Service(name: UIDevice.current.name, type: type)
            listener.newConnectionHandler = { [weak self] connection in
                Task { @MainActor in
                    switch type {
                    case TVLink.updateServiceType: await self?.handleUpdate(connection)
                    case TVLink.remoteServiceType: await self?.handleRemote(connection)
                    default: await self?.handle(connection)
                    }
                }
            }
            listener.stateUpdateHandler = { [weak self] state in
                // A listener that failed ends them all, so the next time the app is on screen starts new ones.
                if case .failed = state { Task { @MainActor in self?.stop() } }
            }
            listener.start(queue: .main)
            listeners.append(listener)
        }
    }

    private func stop() {
        listeners.forEach { $0.cancel() }
        listeners = []
    }

    /// An iPhone brings its profiles up to date: what it holds is added here, nothing is taken away.
    private func handleUpdate(_ connection: NWConnection) async {
        // A big library takes a while to arrive; a phone that says nothing is let go after two minutes.
        let patience = Task { try await Task.sleep(for: .seconds(120)); connection.cancel() }
        defer { patience.cancel(); connection.cancel() }
        do {
            try await PairingChannel.connect(connection)
            let sealed = try await PairingChannel.receive(on: connection)
            let request: TVLink.UpdateRequest
            do {
                request = try TVLink.openUpdateRequest(sealed, keys: model.links)
                // A phone with nothing new to give still asks, to hear what was done here.
                if !request.bundle.profiles.isEmpty, !model.receive(request.bundle) { throw TVLink.Failure.cannotOpen }
                try await PairingChannel.send(Data("ok".utf8), on: connection)
            } catch {
                try? await PairingChannel.send(Data("no".utf8), on: connection)
                return
            }
            // Then what was done here since the phone last heard: nothing if nothing was, sealed with the phone's key if so.
            let news = request.since.map { model.changedAt > $0 } ?? true ? await model.returned(since: request.since) : []
            let reply = news.isEmpty ? Data() : (try? TVLink.sealReturn(news, key: request.key)) ?? Data()
            try? await PairingChannel.send(reply, on: connection)
        } catch {}
    }

    private func handleRemote(_ connection: NWConnection) async {
        let patience = Task { try await Task.sleep(for: .seconds(10)); connection.cancel() }
        defer { patience.cancel(); connection.cancel() }
        do {
            try await PairingChannel.connect(connection)
            let sealed = try await PairingChannel.receive(on: connection, limit: TVLink.largestMessage)
            let (action, key) = try TVLink.openRemote(sealed, keys: model.links)
            let status = model.obey(action)
            try await PairingChannel.send(TVLink.sealStatus(status, key: key), on: connection)
        } catch {}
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
                model.play(command.video, from: command.start, keptOut: command.keptOut)
                try await PairingChannel.send(Data("ok".utf8), on: connection)
            } catch {
                try? await PairingChannel.send(Data("no".utf8), on: connection)
            }
        } catch {}
    }
}

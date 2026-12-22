import Foundation
import Network
import SwiftUI

/// A loopback-only check for the Apple USB transport. Handles a fixed test message only.
@MainActor
final class CableCheck: ObservableObject {
    enum Status { case idle, waiting, responding, succeeded, failed }

    @Published private(set) var status = Status.idle
    private var listener: NWListener?
    private var connection: NWConnection?
    private var deadline: Task<Void, Never>?

    func start() {
        stop()
        do {
            let port: NWEndpoint.Port = 47803
            let parameters = NWParameters.tcp
            parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: port)
            let listener = try NWListener(using: parameters, on: port)
            self.listener = listener
            status = .waiting
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                Task { @MainActor in
                    guard let self, self.listener === listener else { return }
                    if case .failed = state { self.finish(.failed) }
                }
            }
            listener.newConnectionHandler = { [weak self, weak listener] connection in
                Task { @MainActor in
                    guard let self, self.listener === listener, self.connection == nil else {
                        connection.cancel()
                        return
                    }
                    self.respond(on: connection)
                }
            }
            listener.start(queue: .main)
            deadline = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(90)) } catch { return }
                self?.finish(.failed)
            }
        } catch { finish(.failed) }
    }

    private func respond(on connection: NWConnection) {
        self.connection = connection
        status = .responding
        connection.start(queue: .main)
        let prefix = Data("VP-USB-1".utf8)
        let size = prefix.count + 16
        connection.receive(minimumIncompleteLength: size, maximumLength: size) { [weak self, weak connection] data, _, _, error in
            Task { @MainActor in
                guard let self, let connection, self.connection === connection else { return }
                guard error == nil, let data, data.count == size, data.starts(with: prefix) else {
                    self.finish(.failed)
                    return
                }
                let response = Data("VP-USB-OK".utf8) + data.suffix(16)
                connection.send(content: response, completion: .contentProcessed { [weak self, weak connection] error in
                    Task { @MainActor in
                        guard let self, let connection, self.connection === connection else { return }
                        guard error == nil else { self.finish(.failed); return }
                        self.waitForReceipt(on: connection)
                    }
                })
            }
        }
    }

    private func waitForReceipt(on connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1) { [weak self, weak connection] data, _, _, error in
            Task { @MainActor in
                guard let self, let connection, self.connection === connection else { return }
                self.finish(error == nil && data == Data([1]) ? .succeeded : .failed)
            }
        }
    }

    func stop() { finish(.idle) }

    private func finish(_ result: Status) {
        deadline?.cancel()
        deadline = nil
        connection?.cancel()
        connection = nil
        listener?.cancel()
        listener = nil
        status = result
    }
}

struct CableCheckSection: View {
    @StateObject private var cable = CableCheck()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Section {
            switch cable.status {
            case .idle:
                Button(localized("Vérifier le câble USB", "Check USB cable")) { cable.start() }
            case .waiting, .responding:
                ProgressView(localized("En attente de l’outil USB Windows…", "Waiting for the Windows USB tool…"))
                Button(localized("Annuler", "Cancel"), role: .cancel) { cable.stop() }
            case .succeeded:
                Label(localized("Échange USB effectué", "USB exchange completed"), systemImage: "checkmark.circle")
                Button(localized("Recommencer", "Check again")) { cable.start() }
            case .failed:
                Text(localized("Vérification USB interrompue ou expirée.", "The USB check was interrupted or timed out."))
                Button(localized("Réessayer", "Retry")) { cable.start() }
            }
        } footer: {
            Text(localized("Vérifie la liaison avec Windows avant la diffusion vidéo.",
                           "Checks the connection to Windows before video streaming."))
        }
        .onDisappear { cable.stop() }
        .onChange(of: scenePhase) { _, phase in if phase != .active { cable.stop() } }
    }
}

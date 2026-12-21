import SwiftUI
import WebRTC

@main
struct VisionProApp: App {
    @StateObject private var model = ClientModel()
    var body: some Scene {
        WindowGroup {
            Workspace()
                .environmentObject(model)
                .preferredColorScheme(.dark)
        }
    }
}

@MainActor
final class ClientModel: ObservableObject {
    @Published var computers = (try? Vault.computers()) ?? []
    @Published var pending: String?
    @Published private(set) var waitingForCode = false
    private var confirmingCode = false
    @Published var active: PC?
    @Published var busy = false
    @Published var error: String?
    @Published var track: RTCVideoTrack?
    private(set) var display = CGSize(width: 16, height: 9)
    private(set) var stream: Stream?
    private var mediaTask: Task<Void, Never>?
    private var signal: Signaling?
    private var attempt: Task<Void, Never>?

    func connect(_ pc: PC, native: Bool = false) {
        disconnect()
        busy = true
        error = nil
        attempt = Task {
            var current: Signaling?
            do {
                try Task.checkCancellation()
                let connection = try Signaling(pc: pc)
                current = connection
                signal = connection
                try await connection.run(proof: nil, native: native) { [weak self] event in
                    guard let self, self.signal === connection else { return }
                    switch event {
                    case .pending(let sas, _):
                        if native { self.waitingForCode = true }
                        self.pending = sas
                    case .paired: self.pending = nil
                    case .ready(let allowed):
                        self.begin(connection, allowed: allowed)
                        self.active = pc
                        self.busy = false
                        self.computers = (try? Vault.computers()) ?? [pc]
                    case .answer(let sdp, let size):
                        self.display = size
                        self.accept(sdp)
                    case .ended(let reason):
                        if ["expired", "revoked"].contains(reason) { self.error = SignalError(reason).localizedDescription }
                    }
                }
            } catch {
                if !Task.isCancelled, signal === current { report(error) }
            }
            if !Task.isCancelled, signal === current { disconnect() }
        }
    }

    func verifyCode(_ code: String) {
        guard waitingForCode, !confirmingCode, let connection = signal else { return }
        confirmingCode = true
        Task {
            do {
                try await connection.confirmNative(code)
                if signal === connection { waitingForCode = false }
            } catch {
                if signal === connection {
                    disconnect()
                    report(error)
                }
            }
            if signal === connection { confirmingCode = false }
        }
    }

    func report(_ failure: Error) {
        error = (failure as? SignalError)?.localizedDescription ?? (failure as? WireError)?.localizedDescription
            ?? SignalError("network").localizedDescription
    }

    private func begin(_ connection: Signaling, allowed: Bool) {
        mediaTask = Task {
            do {
                try Task.checkCancellation()
                let media = try Stream(allowed: allowed)
                stream = media
                media.onFailure = { [weak self] in self?.mediaFailure() }
                try await media.start(connection)
            } catch { if !Task.isCancelled { mediaFailure() } }
        }
    }

    private func accept(_ sdp: String) {
        mediaTask = Task {
            do {
                guard let stream else { throw SignalError("media") }
                let video = try await stream.answer(sdp)
                if !Task.isCancelled { track = video }
            } catch { if !Task.isCancelled { mediaFailure() } }
        }
    }

    private func mediaFailure() {
        report(SignalError("media"))
        disconnect()
    }

    func disconnect() {
        mediaTask?.cancel()
        stream?.close()
        stream = nil
        track = nil
        let previous = attempt
        if let signal {
            Task {
                await signal.close()
                previous?.cancel()
            }
        } else { previous?.cancel() }
        signal = nil
        active = nil
        pending = nil
        waitingForCode = false
        confirmingCode = false
        busy = false
    }
}

struct PairView: View {
    @EnvironmentObject var model: ClientModel
    @StateObject private var nearby = Nearby()
    @State private var code = ""

    var body: some View {
        Form {
            if model.waitingForCode {
                Section {
                    SecureField(localized("Code du PC", "PC code"), text: $code)
                        .keyboardType(.numberPad)
                        .onChange(of: code) { _, value in
                            code = String(decoding: value.utf8.filter { (48...57).contains($0) }.prefix(6), as: UTF8.self)
                        }
                    Button(localized("Valider le code", "Verify code")) {
                        model.verifyCode(code)
                        code = ""
                    }.disabled(code.count != 6)
                } footer: {
                    Text(localized("Saisissez les six chiffres affichés sur Windows, puis autorisez la connexion sur le PC.",
                                   "Enter the six digits shown on Windows, then allow the connection on the PC."))
                }
            } else if let sas = model.pending, !sas.isEmpty {
                Section {
                    Text(sas).font(.largeTitle.monospacedDigit()).privacySensitive()
                } header: {
                    Text(localized("Comparez ce nombre avec le PC avant d’accepter sur le PC",
                                   "Compare this number with the PC before approving on the PC"))
                }
            }
            if model.busy || model.active != nil {
                if let pc = model.active {
                    Text(pc.name)
                } else if !model.waitingForCode {
                    ProgressView(model.pending == "" ? localized("Autorisez la connexion sur le PC.", "Allow the connection on the PC.") :
                                                       localized("Connexion au PC…", "Connecting to PC…"))
                }
                Button(localized("Annuler", "Cancel"), role: .cancel) { model.disconnect() }
            } else {
                Section {
                    if nearby.computers.isEmpty {
                        ProgressView(localized("Recherche de PC…", "Searching for PCs…"))
                    }
                    ForEach(nearby.computers) { pc in
                        Button {
                            code = ""
                            model.connect(pc, native: !model.computers.contains { $0.id == pc.id })
                        } label: {
                            Label(pc.name, systemImage: "desktopcomputer")
                        }
                    }
                } header: {
                    Text(localized("PC sur le réseau local", "PCs on the local network"))
                } footer: {
                    Text(localized("Ouvrez « Connecter un appareil » sur Windows. Le PC et l’iPad doivent être sur le même réseau.",
                                   "Open Connect Device on Windows. The PC and iPad must be on the same network."))
                }
            }
            if let error = model.error { Text(error).foregroundStyle(.red) }
        }
        .onAppear { nearby.start() }
        .onDisappear {
            nearby.stop()
            code = ""
        }
        .onChange(of: model.waitingForCode) { _, waiting in
            if !waiting { code = "" }
        }
    }
}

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
    @Published var active: PC?
    @Published var busy = false
    @Published var error: String?
    @Published var track: RTCVideoTrack?
    private(set) var display = CGSize(width: 16, height: 9)
    private(set) var stream: Stream?
    private var mediaTask: Task<Void, Never>?
    private var signal: Signaling?
    private var attempt: Task<Void, Never>?

    func connect(_ pc: PC, proof: PairProof? = nil) {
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
                try await connection.run(proof: proof) { [weak self] event in
                    guard let self, self.signal === connection else { return }
                    switch event {
                    case .pending(let sas, _):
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
        busy = false
    }
}

struct PairView: View {
    @EnvironmentObject var model: ClientModel
    @StateObject private var nearby = Nearby()
    @State private var selectedPC: PC?
    @State private var code = ""

    var body: some View {
        Form {
            if let pc = selectedPC, !model.busy, model.active == nil, model.pending == nil {
                Section {
                    SecureField(localized("Code du PC", "PC code"), text: $code)
                        .keyboardType(.numberPad)
                        .onChange(of: code) { _, value in
                            code = String(decoding: value.utf8.filter { (48...57).contains($0) }.prefix(6), as: UTF8.self)
                        }
                    Button(localized("Connecter", "Connect")) {
                        let proof = PairProof(kind: .code, secret: code)
                        code = ""
                        model.connect(pc, proof: proof)
                    }.disabled(code.count != 6)
                    Button(localized("Choisir un autre PC", "Choose another PC"), role: .cancel) {
                        selectedPC = nil
                        code = ""
                    }
                } footer: {
                    Text(localized("Saisissez le code affiché dans « Connecter un appareil » sur Windows. Comparez ensuite le nombre affiché et autorisez la connexion sur le PC.",
                                   "Enter the code shown in Connect Device on Windows. Then compare the displayed number and allow the connection on the PC."))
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
                } else {
                    ProgressView(model.pending == nil ? localized("Connexion au PC…", "Connecting to PC…") :
                                                       localized("Autorisez la connexion sur le PC.", "Allow the connection on the PC."))
                }
                Button(localized("Annuler", "Cancel"), role: .cancel) { model.disconnect() }
            } else if selectedPC == nil {
                Section {
                    if nearby.computers.isEmpty {
                        ProgressView(localized("Recherche de PC…", "Searching for PCs…"))
                    }
                    ForEach(nearby.computers) { pc in
                        Button {
                            if model.computers.contains(where: { $0.id == pc.id }) {
                                model.connect(pc)
                            } else {
                                selectedPC = pc
                                code = ""
                            }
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
    }
}

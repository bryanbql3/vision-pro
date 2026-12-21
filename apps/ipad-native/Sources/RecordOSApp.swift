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
                    case .pending(let sas, _): self.pending = sas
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
    @State private var host = ""
    @State private var authority = ""
    @State private var identity = ""
    @State private var code = ""
    @State private var link: PairLink?
    @State private var scanning = false
    @State private var resolving = false

    var body: some View {
        Form {
            if let sas = model.pending {
                Section(localized("Comparez ce nombre avec le PC avant d’accepter sur le PC", "Compare this number with the PC before approving on the PC")) {
                    Text(sas).font(.largeTitle.monospacedDigit()).privacySensitive()
                }
            }
            if model.busy || model.active != nil {
                if let pc = model.active { Text(pc.name) } else { ProgressView() }
                Button(localized("Déconnexion", "Disconnect"), role: .destructive) { model.disconnect() }
            } else {
                Section(localized("Jumelage", "Pairing")) {
                    if let link {
                        Text(link.name)
                        Button(localized("Utiliser un code", "Use a code")) { self.link = nil }
                    } else {
                        Button(localized("Scanner le QR du PC", "Scan PC QR code")) { scanning = true }
                        ForEach(nearby.hosts, id: \.self) { value in Button(value) { host = value } }
                        TextField(localized("Hôte du PC", "PC host"), text: $host)
                        TextField(localized("Empreinte d’identité du PC", "PC identity fingerprint"), text: $identity)
                        SecureField(localized("Code à six chiffres", "Six-digit code"), text: $code).keyboardType(.numberPad)
                    }
                    TextField(localized("SHA-256 de l’autorité du PC", "PC authority SHA-256"), text: $authority)
                    Text(localized("Vérifiez l’empreinte de l’autorité directement sur le PC.", "Verify the authority fingerprint directly on the PC.")).font(.footnote).foregroundStyle(.secondary)
                    Button(localized("Jumeler", "Pair")) { pair() }.disabled(resolving)
                }
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            if let error = model.error { Text(error).foregroundStyle(.red) }
        }
        .onAppear { nearby.start() }
        .onDisappear { nearby.stop() }
        .sheet(isPresented: $scanning) {
            QRScanner { raw in
                scanning = false
                guard let raw, let parsed = try? PairLink(raw) else { model.report(SignalError("qr")); return }
                link = parsed
                code = ""
            }
        }
    }

    private func pair() {
        resolving = true
        Task {
            defer { resolving = false }
            do {
                let ca = try Enrollment.hex(authority, count: 32)
                if let link {
                    let pc = PC(host: link.host, name: link.name, fingerprint: link.fingerprint, authority: ca)
                    model.connect(pc, proof: PairProof(kind: .qr, secret: link.token))
                    self.link = nil
                } else {
                    guard code.utf8.count == 6, code.utf8.allSatisfy({ (48...57).contains($0) }) else {
                        throw SignalError("code")
                    }
                    let proof = PairProof(kind: .code, secret: code)
                    code = ""
                    let pc = try await Enrollment.manual(host: host, authority: ca, identity: identity)
                    model.connect(pc, proof: proof)
                }
            } catch { model.report(error) }
        }
    }
}

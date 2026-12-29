import Combine
import SwiftUI
import WebRTC

@main
struct VisionProApp: App {
    @StateObject private var model = ClientModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            Workspace()
                .environmentObject(model)
                .environmentObject(model.cable)
                .preferredColorScheme(.dark)
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active: model.foreground()
            case .background: model.background()
            default: break
            }
        }
    }
}

/// Which way the user allows the app to reach the PC.
enum ConnectionPreference: String, CaseIterable, Identifiable {
    case auto, cable, wifi

    var id: String { rawValue }
    var title: String {
        switch self {
        case .auto: return localized("Automatique", "Automatic")
        case .cable: return localized("Câble seulement", "Cable only")
        case .wifi: return localized("Wi‑Fi seulement", "Wi‑Fi only")
        }
    }

    static var current: ConnectionPreference {
        ConnectionPreference(rawValue: UserDefaults.standard.string(forKey: "connection") ?? "") ?? .auto
    }

    /// Routes to try, best first: the cable when this PC is on the other end of it, then Wi-Fi.
    func routes(cable port: UInt16?) -> [Route] {
        var list: [Route] = []
        if self != .wifi, let port { list.append(.cable(port: port)) }
        if self != .cable { list.append(.network) }
        return list
    }
}

/// What to do when a PC shows up on the cable.
enum CableArrival: Equatable {
    case ignore, open, move

    /// `route` is the one in use or being tried for the PC being opened (`target`).
    static func decide(peer: String, target: String?, route: Route?, pairing: Bool, automatic: Bool) -> CableArrival {
        guard let target else { return automatic ? .open : .ignore }
        // A Wi-Fi session, or a Wi-Fi attempt still looking for the PC, gives way to the cable.
        return target == peer && route == .network && !pairing ? .move : .ignore
    }
}

/// The picture currently on screen and the way input goes back.
struct LiveSession: Identifiable {
    let id = UUID()
    let link: any MediaLink
    /// Set for a Wi-Fi (WebRTC) session.
    let track: RTCVideoTrack?
    /// Set for a cable session.
    let cable: CableStream?
}

private enum Outcome {
    /// The PC ended the session.
    case finished(String)
    /// The link broke after the session was running.
    case dropped
    /// This route never reached the PC.
    case unreachable(Error)
    /// The PC or the protocol refused: trying another route would not help.
    case rejected(Error)
}

@MainActor
final class ClientModel: ObservableObject {
    @Published var computers = (try? Vault.computers()) ?? []
    @Published var pending: String?
    @Published var active: PC?
    @Published var busy = false
    @Published var error: String?
    @Published private(set) var media: LiveSession?
    /// True from the first picture until the user leaves or the connection is given up.
    @Published private(set) var inSession = false
    /// The cable session is being reopened: the last picture stays on screen meanwhile.
    @Published private(set) var recovering = false
    @Published private(set) var latency: Int?
    @Published private(set) var samples: [Int] = []
    func percentile(_ fraction: Double) -> String {
        guard !samples.isEmpty else { return "—" }
        let index = max(0, Int(ceil(Double(samples.count) * fraction)) - 1)
        return String(samples.sorted()[index]) + " ms"
    }
    @Published private(set) var display = CGSize(width: 16, height: 9)
    /// The PC sends no picture: the iPad is a drawing tablet.
    @Published private(set) var pictureless = false
    /// Creative application in front on the PC, and what its add-on reports.
    @Published private(set) var detected: CreativeApp?
    @Published private(set) var appContext: AppContext?
    let cable = CableBridge()

    private var signal: Signaling?
    private var attempt: Task<Void, Never>?
    private var mediaTask: Task<Void, Never>?
    private var pinger: Task<Void, Never>?
    private var stream: Stream?
    private var cableStream: CableStream?
    private var resume: PC?
    /// The PC being opened, and the route in use or being tried.
    private var target: PC?
    private var route: Route?
    private var pairing = false
    private var peers: AnyCancellable?
    /// Why the previous session broke, told to the PC once it is back.
    private var cut: String?

    init() {
        peers = cable.$peer.removeDuplicates().sink { [weak self] peer in
            // Published fires before the property changes: act on the next turn.
            Task { @MainActor in self?.cableChanged(peer) }
        }
        cable.start()
    }

    func foreground() {
        cable.start()
        if let pc = resume, attempt == nil { connect(pc) }
        resume = nil
    }

    func background() {
        // iPadOS suspends the app: close cleanly and come back afterwards.
        if inSession { resume = active }
        disconnect()
        cable.stop()
    }

    private func cableChanged(_ peer: PC?) {
        guard let peer, ConnectionPreference.current != .wifi, computers.contains(where: { $0.id == peer.id })
        else { return }
        let automatic = UserDefaults.standard.object(forKey: "autoConnect") as? Bool ?? true
        switch CableArrival.decide(peer: peer.id, target: target?.id, route: route, pairing: pairing, automatic: automatic) {
        case .ignore: break
        case .open: connect(peer)
        case .move: connect(peer, keepingScreen: inSession)
        }
    }

    /// The PC last reached by cable: its cable is waited for before trying Wi-Fi.
    private var cabled: String? {
        get { UserDefaults.standard.string(forKey: "cabledPC") }
        set { UserDefaults.standard.set(newValue, forKey: "cabledPC") }
    }

    func connect(_ pc: PC, proof: PairProof? = nil, keepingScreen: Bool = false) {
        disconnect(keepingScreen: keepingScreen)
        busy = true
        error = nil
        target = pc
        pairing = proof != nil && !computers.contains { $0.id == pc.id }
        attempt = Task { [weak self] in
            await self?.run(pc, proof: proof)
        }
    }

    private func run(_ pc: PC, proof: PairProof?) async {
        var failure: Error?
        /// When the running session broke; it is given 25 seconds to come back, a minute on the cable.
        var broken: Date?
        while !Task.isCancelled {
            busy = true
            route = nil
            let preference = ConnectionPreference.current
            if preference == .cable || preference == .auto && cabled == pc.id {
                // Back from the background, or after a cut, the PC needs a moment to open its tunnel.
                await cable.wait(for: pc, upTo: .milliseconds(2500))
                if Task.isCancelled { return }
            }
            let port = cable.peer?.id == pc.id ? cable.proxyPort : nil
            var outcome = Outcome.unreachable(SignalError("cable"))
            for next in preference.routes(cable: port) {
                // A PC this iPad already knows is opened with its key, never paired again.
                let known = computers.contains { $0.id == pc.id }
                let started = Date()
                route = next
                outcome = await session(pc, route: next, proof: known ? nil : proof)
                if Task.isCancelled { return }
                if case .unreachable = outcome { continue }
                if Date().timeIntervalSince(started) > 10 { broken = nil }
                break
            }
            switch outcome {
            case .finished(let reason) where ["link", "stopped", "error"].contains(reason):
                failure = SignalError("network")
            case .finished(let reason):
                if ["expired", "revoked"].contains(reason) { failure = SignalError(reason) }
                else { failure = nil }
                finish(failure)
                return
            case .dropped:
                failure = SignalError("network")
            case .unreachable(let error):
                failure = error
            case .rejected(let error):
                finish(error)
                return
            }
            let since = broken ?? Date()
            broken = since
            let patience: TimeInterval = cable.peer?.id == pc.id ? 60 : 25
            if !inSession || Date().timeIntervalSince(since) > patience { break }
            try? await Task.sleep(for: .milliseconds(250))
        }
        if !Task.isCancelled { finish(failure) }
    }

    private func finish(_ failure: Error?) {
        if let failure { report(failure) }
        endMedia()
        attempt = nil
        signal = nil
        target = nil
        route = nil
        pairing = false
        active = nil
        pending = nil
        busy = false
        inSession = false
    }

    private func session(_ pc: PC, route: Route, proof: PairProof?) async -> Outcome {
        var ready = false
        do {
            let connection = try Signaling(pc: pc, route: route)
            signal = connection
            // A newer attempt may already own the screen by the time this one unwinds.
            defer {
                if signal === connection {
                    if ready { cut = connection.reason ?? "connection closed" }
                    pauseMedia()
                }
            }
            let reason = try await connection.run(proof: proof) { [weak self] event in
                guard let self, self.signal === connection else { return }
                if case .ready = event { ready = true }
                self.handle(event, connection, pc)
            }
            return .finished(reason)
        } catch let refusal as SignalError {
            return .rejected(refusal)
        } catch let refusal as WireError {
            // A damaged frame in a running session only calls for a new one.
            return ready ? .dropped : .rejected(refusal)
        } catch {
            return ready ? .dropped : .unreachable(error)
        }
    }

    private func handle(_ event: Signaling.Event, _ connection: Signaling, _ pc: PC) {
        switch event {
        case .pending(let sas, _): pending = sas
        case .paired:
            pending = nil
            pairing = false
        case .ready(let allowed):
            WheelStore.selectPC(pc.fingerprint)
            active = pc
            busy = false
            if connection.route.isCable { cabled = pc.id } else if cabled == pc.id { cabled = nil }
            computers = (try? Vault.computers()) ?? [pc]
            begin(connection, allowed: allowed)
        case .answer(let sdp, let size):
            display = size
            accept(sdp)
        case .picture(let hidden): pictureless = hidden
        case .cableAnswer(let size):
            display = size
            recovering = false
            if let cableStream {
                show(LiveSession(link: cableStream, track: nil, cable: cableStream))
            }
        case .latency(let value): measured(value)
        case .control(let message): cableStream?.control(message)
        case .permission(let allowed):
            stream?.setAllowed(allowed)
            cableStream?.setAllowed(allowed)
        }
    }

    private func begin(_ connection: Signaling, allowed: Bool) {
        do {
            if connection.route.isCable {
                let media: CableStream
                if let cableStream {
                    media = cableStream
                    media.resume(on: connection, allowed: allowed)
                } else {
                    media = CableStream(allowed: allowed, signal: connection)
                    cableStream = media
                }
                media.onControl = { [weak self] message in self?.received(message, connection) }
                try media.start()
                if let cut { media.player.report("back after: \(cut)") }
                cut = nil
            } else {
                // From the cable to Wi-Fi: the held picture makes way for the new one.
                if cableStream != nil { endMedia() }
                let media = try Stream(allowed: allowed)
                stream = media
                media.onFailure = { [weak self] in self?.mediaFailure() }
                media.onControl = { [weak self] message in
                    MainActor.assumeIsolated { self?.received(message, connection) }
                }
                mediaTask = Task { [weak self] in
                    do { try await media.start(connection) }
                    catch { if !Task.isCancelled { self?.mediaFailure() } }
                }
            }
        } catch { mediaFailure() }
    }

    private func accept(_ sdp: String) {
        mediaTask = Task { [weak self] in
            do {
                guard let self, let stream = self.stream else { return }
                let video = try await stream.answer(sdp)
                if !Task.isCancelled { self.show(LiveSession(link: stream, track: video, cable: nil)) }
            } catch { if !Task.isCancelled { self?.mediaFailure() } }
        }
    }

    private func show(_ session: LiveSession) {
        // A renegotiation keeps the same screen: only a new transport replaces it.
        if media?.link !== session.link { media = session }
        inSession = true
        UIApplication.shared.isIdleTimerDisabled = true
        pinger?.cancel()
        // The cable connection measures itself.
        guard session.cable == nil else { return }
        let link = session.link
        pinger = Task {
            var id = 0
            while !Task.isCancelled {
                id += 1
                link.command(["t": "ping", "id": id, "t0": Date().timeIntervalSince1970 * 1000])
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func received(_ message: Message, _ connection: Signaling) {
        guard signal === connection else { return }
        switch message["t"] as? String {
        case "pong":
            if let sent = message["t0"] as? Double {
                let elapsed = Date().timeIntervalSince1970 * 1000 - sent
                guard (0...60000).contains(elapsed) else { return }
                measured(Int(elapsed.rounded()))
            }
        case "video.applied":
            if let size = try? Signaling.videoSize(message) {
                display = size
                pictureless = Signaling.pictureless(message)
            }
        case "app.active":
            // Any other window (desktop, browser) has no ring.
            detected = (message["profile"] as? String).flatMap(CreativeApp.init(rawValue:))
        case "app.context":
            appContext = AppContext(message: message)
        case "ring.config":
            if let document = RingDocument(message: message), let newer = WheelStore.merge(document) {
                media?.link.command(newer.message)
            }
        case "video.renegotiate":
            restartVideo()
        default: break
        }
    }

    private func measured(_ value: Int) {
        latency = value
        samples.append(value)
        if samples.count > 300 { samples.removeFirst() }
    }

    /// An edit made on the iPad goes to the PC at once when a session is open.
    func sendRing() { media?.link.command(WheelStore.document().message) }

    /// Asks the PC for a new picture (or none) inside the running session.
    func restartVideo() {
        guard let connection = signal else { return }
        if let cableStream {
            try? cableStream.start()
        } else if let stream {
            let allowed = stream.allowed
            mediaTask?.cancel()
            stream.close()
            self.stream = nil
            media = nil
            begin(connection, allowed: allowed)
        }
    }

    func report(_ failure: Error) {
        error = (failure as? SignalError)?.localizedDescription ?? (failure as? WireError)?.localizedDescription
            ?? SignalError("network").localizedDescription
    }

    private func mediaFailure() {
        report(SignalError("media"))
        disconnect()
    }

    /// The connection ended. On the cable the picture stays up while the session is reopened.
    private func pauseMedia() {
        guard inSession, cableStream != nil, media?.cable != nil else { return endMedia() }
        recovering = true
        latency = nil
    }

    private func endMedia() {
        recovering = false
        mediaTask?.cancel()
        mediaTask = nil
        pinger?.cancel()
        pinger = nil
        stream?.close()
        stream = nil
        cableStream?.close()
        cableStream = nil
        media = nil
        latency = nil
        samples.removeAll()
        detected = nil
        appContext = nil
        UIApplication.shared.isIdleTimerDisabled = false
    }

    func disconnect(keepingScreen: Bool = false) {
        cut = nil
        let previous = attempt
        previous?.cancel()
        attempt = nil
        endMedia()
        if let signal {
            Task { await signal.close() }
        }
        signal = nil
        target = nil
        route = nil
        pairing = false
        active = nil
        pending = nil
        busy = false
        if !keepingScreen { inSession = false }
    }

    func forget(_ pc: PC) {
        if active?.id == pc.id { disconnect() }
        do {
            try Vault.forget(pc)
            computers = try Vault.computers()
        } catch { report(error) }
    }
}

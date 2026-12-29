import CryptoKit
import Foundation

typealias Message = [String: Any]

struct PairProof {
    enum Kind: String { case code, qr }
    let kind: Kind
    let secret: String
}

/// How a session reaches the PC.
enum Route: Equatable {
    /// The local network (Wi-Fi), with WebRTC video.
    case network
    /// The USB cable, through the bridge listening on this loopback port.
    case cable(port: UInt16)

    var isCable: Bool { self != .network }
}

struct SignalState {
    enum Phase { case hello, reveal, secure, pending, approved, ready, rotating, closed }
    private(set) var phase: Phase = .hello

    mutating func receive(_ type: String) throws {
        switch (phase, type) {
        case (.hello, "hello"): phase = .reveal
        case (.reveal, "reveal"): phase = .secure
        case (.secure, "pair.pending"): phase = .pending
        case (.pending, "pair.result"): phase = .approved
        case (.approved, "session.ready"), (.secure, "session.ready"): phase = .ready
        case (.ready, "rtc.answer"), (.ready, "cable.answer"), (.ready, "cable.control"),
             (.ready, "session.permission"), (.ready, "link.usb"): break
        case (.ready, "device.rotate"): phase = .rotating
        case (.rotating, "device.rotated"): phase = .closed
        case (.closed, _): throw SignalError("protocol")
        case (_, "session.end"), (_, "session.close"), (_, "error"): phase = .closed
        default: throw SignalError("protocol")
        }
    }
}

/// The encrypted conversation with the PC. Nothing here waits for the interface: receiving,
/// decrypting, acknowledging and the once-a-second ping go on even if the screen is busy, so a slow
/// moment of the interface never looks like an unplugged cable. Events reach the main actor in order.
final class Signaling: @unchecked Sendable {
    enum Event {
        case pending(String, Int), paired, ready(Bool), answer(String, CGSize), cableAnswer(CGSize)
        case control(Message), permission(Bool)
        /// Round trip of a ping over the cable, in milliseconds.
        case latency(Int)
        /// Whether the PC sends no picture; comes just before the answer.
        case picture(Bool)
    }

    private let pc: PC
    let route: Route
    private let session: URLSession
    private let socket: URLSessionWebSocketTask
    /// Protects everything below that sending, receiving and the watchdog share.
    private let lock = NSLock()
    private var state = SignalState()
    private var tx: FrameCipher?
    /// Only the receive loop uses it.
    private var rx: FrameCipher?
    private var epochStart = ContinuousClock.now
    private var sessionID = ""
    private var rotation: P256.Signing.PrivateKey?
    private var stopped = false
    private var closing = false
    private var lastHeard = ContinuousClock.now
    private var watch: Task<Void, Never>?
    private var pinger: Task<Void, Never>?
    private var cut: String?
    private var binary: ((Data) -> Void)?

    /// Why this side gave the connection up, for the PC's log.
    var reason: String? { lock.withLock { cut } }
    /// Receives each decrypted binary message, off the main thread. Set before video is requested.
    func onBinary(_ handler: @escaping (Data) -> Void) { lock.withLock { binary = handler } }
    private var isStopped: Bool { lock.withLock { stopped } }

    init(pc: PC, route: Route) throws {
        var endpoint = try pc.endpoint()
        self.pc = pc
        self.route = route
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = route.isCable ? 8 : 20
        config.tlsMinimumSupportedProtocolVersion = .TLSv13
        let trust: PinnedTLS
        if case .cable(let port) = route {
            guard let local = URL(string: "wss://127.0.0.1:\(port)/ws") else { throw SignalError("cable") }
            endpoint = local
            config.connectionProxyDictionary = [:]
            trust = PinnedTLS(host: pc.host, authority: pc.authority, address: "127.0.0.1", port: Int(port))
        } else {
            trust = PinnedTLS(host: pc.host, authority: pc.authority)
        }
        let client = URLSession(configuration: config, delegate: trust, delegateQueue: nil)
        session = client
        socket = client.webSocketTask(with: endpoint)
        socket.maximumMessageSize = route.isCable ? 16 * 1024 * 1024 : 65536
    }

    /// Time to reach the PC before another route is tried. A first pairing may have to wait for the
    /// local network permission.
    static func reach(_ route: Route, pairing: Bool) -> Duration {
        pairing ? .seconds(20) : route.isCable ? .seconds(5) : .seconds(6)
    }
    /// The PC answers a ping every second over the cable: past this silence the link is dead.
    static let silence = Duration.seconds(4)

    /// Ends the connection when the PC does not answer, or stops talking.
    private func supervise(pairing: Bool) {
        let started = ContinuousClock.now
        let limit = Self.reach(route, pairing: pairing)
        let task = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, self.check(started, limit, pairing: pairing) else { return }
            }
        }
        lock.withLock { watch = task }
    }

    /// Returns false once there is nothing left to watch.
    private func check(_ started: ContinuousClock.Instant, _ limit: Duration, pairing: Bool) -> Bool {
        lock.withLock {
            guard !stopped else { return false }
            let phase = state.phase
            let opening = phase == .hello || phase == .reveal || (phase == .secure && !pairing)
            if opening && started.duration(to: .now) > limit {
                cut = "PC not reached"
            } else if route.isCable && phase == .ready && lastHeard.duration(to: .now) > Self.silence {
                cut = "nothing received for 4 s"
            } else {
                return true
            }
            socket.cancel(with: .goingAway, reason: nil)
            return false
        }
    }

    /// Measures the round trip once a second over the cable; the answers also prove the link is alive.
    private func ping() {
        let task = Task { [weak self] in
            var id = 0
            while !Task.isCancelled {
                guard let self, !self.isStopped else { return }
                id += 1
                self.enqueue(["t": "cable.control", "m": ["t": "ping", "id": id, "t0": Self.now] as Message])
                try? await Task.sleep(for: .seconds(1))
            }
        }
        let previous = lock.withLock { () -> Task<Void, Never>? in
            defer { pinger = task }
            return pinger
        }
        previous?.cancel()
    }

    private static var now: Double { Date().timeIntervalSince1970 * 1000 }

    func cancel() {
        lock.withLock {
            stopped = true
            watch?.cancel()
            pinger?.cancel()
            binary = nil
            tx = nil
        }
        socket.cancel(with: .normalClosure, reason: nil)
        session.invalidateAndCancel()
    }

    func close() async {
        let last = lock.withLock { () -> String? in
            guard state.phase == .ready, !stopped, !closing else { return nil }
            closing = true
            return try? sealed(["t": "session.close"])
        }
        if let last {
            // Say goodbye, but never wait on a dead link.
            let limit = Task { [weak self] in
                try? await Task.sleep(for: .seconds(1))
                if !Task.isCancelled { self?.cancel() }
            }
            try? await socket.send(.string(last))
            limit.cancel()
        }
        cancel()
    }

    private func write(_ data: Data) async throws {
        guard data.count <= 65536 else { throw WireError.size }
        try await socket.send(.string(String(decoding: data, as: UTF8.self)))
    }

    private func plain(_ message: Message) async throws {
        try await write(JSONSerialization.data(withJSONObject: message))
    }

    private func parse(_ data: Data) throws -> Message {
        guard let message = try JSONSerialization.jsonObject(with: data) as? Message,
              let type = message["t"] as? String else { throw WireError.malformed }
        if type == "error" { throw SignalError(message["code"] as? String ?? "protocol") }
        return message
    }

    private func receive() async throws -> Message {
        while !isStopped {
            let text: String
            let incoming = try await socket.receive()
            let (ready, binary) = lock.withLock { () -> (Bool, ((Data) -> Void)?) in
                lastHeard = .now
                return (state.phase == .ready, self.binary)
            }
            switch incoming {
            case .string(let value): text = value
            case .data(let data):
                guard route.isCable, ready, let rx else { throw WireError.malformed }
                binary?(try rx.openBinary(data))
                continue
            @unknown default: throw WireError.malformed
            }
            let bytes = Data(text.utf8)
            var message = try parse(bytes)
            if let rx {
                let frame = try JSONDecoder().decode(EncryptedFrame.self, from: bytes)
                message = try parse(rx.open(frame))
                if message["t"] as? String == "rekey" {
                    guard let next = message["epoch"] as? UInt32 else { throw WireError.malformed }
                    try rx.advance(to: next)
                    continue
                }
            }
            guard let type = message["t"] as? String else { throw WireError.malformed }
            if type == "device.rotate" { throw WireError.malformed }
            if type == "rtc.error" { throw SignalError("media") }
            try lock.withLock { try state.receive(type) }
            return message
        }
        throw CancellationError()
    }

    /// Hands one message to the socket, which keeps them in order. Called with the lock held: sealing
    /// and sending are one step, so a pen sample never waits for the previous one to leave.
    private func post(_ message: URLSessionWebSocketTask.Message) {
        socket.send(message) { [socket] error in
            if error != nil { socket.cancel(with: .goingAway, reason: nil) }
        }
    }

    /// Sends one encrypted JSON message, from any thread.
    func enqueue(_ message: Message) {
        send { .string(try self.sealed(message)) }
    }

    /// Sends one encrypted binary message (cable input and frame acknowledgements), from any thread.
    func sendBinary(_ data: Data) {
        send {
            guard let tx = self.tx else { throw SignalError("protocol") }
            return .data(try tx.sealBinary(data))
        }
    }

    private func send(_ seal: () throws -> URLSessionWebSocketTask.Message) {
        lock.withLock {
            guard !stopped, !closing else { return }
            do {
                let frame = try seal()
                let rekey = try rekeyIfNeeded()
                post(frame)
                if let rekey { post(.string(String(decoding: rekey, as: UTF8.self))) }
            } catch { socket.cancel(with: .goingAway, reason: nil) }
        }
    }

    private func rekeyIfNeeded() throws -> Data? {
        guard let tx, tx.sequence >= 50_000 || epochStart.duration(to: .now) >= .seconds(600) else { return nil }
        guard tx.epoch < UInt32.max else { throw WireError.sequence }
        let next = tx.epoch + 1
        let announcement: Message = ["t": "rekey", "epoch": next]
        let frame = try tx.seal(JSONSerialization.data(withJSONObject: announcement))
        try tx.advance(to: next)
        epochStart = .now
        return try JSONEncoder().encode(frame)
    }

    private func sealed(_ message: Message) throws -> String {
        guard let tx else { throw SignalError("protocol") }
        let frame = try JSONEncoder().encode(tx.seal(JSONSerialization.data(withJSONObject: message)))
        guard frame.count <= 65536 else { throw WireError.size }
        return String(decoding: frame, as: UTF8.self)
    }

    func offer(_ message: Message) throws {
        guard lock.withLock({ state.phase == .ready }),
              ["rtc.offer", "cable.offer"].contains(message["t"] as? String ?? "")
        else { throw WireError.sequence }
        enqueue(message)
    }

    func rotate() throws {
        try lock.withLock { try state.receive("device.rotate") }
        let key = P256.Signing.PrivateKey()
        let raw = key.publicKey.x963Representation
        var message = Data("Vision-Pro/1 rotate".utf8)
        for field in [Data(sessionID.utf8), raw] {
            withUnsafeBytes(of: UInt32(field.count).bigEndian) { message.append(contentsOf: $0) }
            message.append(field)
        }
        lock.withLock { rotation = key }
        let sig = try key.signature(for: message).rawRepresentation
        enqueue(["t": "device.rotate", "newPub": raw.base64URL, "sig": sig.base64URL])
    }

    /// Runs until the session ends; returns the reason the PC gave.
    func run(proof: PairProof?, event handler: @escaping @MainActor (Event) -> Void) async throws -> String {
        defer { cancel() }
        func event(_ value: Event) {
            // Never waited for: the next frame must be read even if the interface is busy.
            DispatchQueue.main.async { MainActor.assumeIsolated { handler(value) } }
        }
        let known = try Vault.computers().first { $0.id == pc.id }
        guard known == nil ? proof != nil : known?.authority == pc.authority else { throw SignalError("pin") }
        let key = try Vault.identity(for: pc, pairing: proof != nil)
        let pub = key.publicKey.x963Representation
        let device = Identity.id(pub)
        socket.resume()
        supervise(pairing: proof != nil)
        let hello = try await receive()
        guard hello["v"] as? Int == 1 else { throw SignalError("version") }
        let agent = try hello.bytes("agentPub", 65)
        guard pc.fingerprint == Identity.fingerprint(agent), hello["agentId"] as? String == pc.agentID else {
            throw SignalError("pin")
        }
        let commit = try hello.bytes("commit", 32)
        let ephemeral = P256.KeyAgreement.PrivateKey()
        let client = ephemeral.publicKey.x963Representation
        let nonce = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        let mode: Transcript.Mode = proof == nil ? .auth : .pair
        try await plain(["t": "init", "v": 1, "mode": mode.rawValue, "clientEph": client.base64URL,
                         "nC": nonce.base64URL, "deviceId": device, "devicePub": pub.base64URL,
                         "deviceName": "Vision-Pro iOS", "deviceKind": "ipad"])
        let reveal = try await receive()
        let server = try reveal.bytes("serverEph", 65)
        let serverNonce = try reveal.bytes("nS", 32)
        guard try Transcript.commitment(ephemeral: server, nonce: serverNonce) == commit else {
            throw WireError.authentication
        }
        let hash = try Transcript(agentId: pc.agentID, agentPub: agent, commit: commit, mode: mode,
                                  clientEph: client, clientNonce: nonce, deviceId: device, devicePub: pub,
                                  deviceName: "Vision-Pro iOS", deviceKind: "ipad",
                                  serverEph: server, serverNonce: serverNonce).digest()
        guard Identity.verify(try reveal.bytes("sig", 64), transcript: hash, role: .agent, publicKey: agent)
        else { throw SignalError("bad_signature") }
        let keys = try SessionKeys.agree(using: ephemeral, peer: server, transcript: hash)
        sessionID = keys.sessionId
        try await plain(["t": "prove", "sig": try Identity.sign(hash, as: .device, using: key).base64URL])
        lock.withLock { tx = FrameCipher(keys: keys, direction: .c2s) }
        rx = FrameCipher(keys: keys, direction: .s2c)
        if let proof {
            let mac = SessionKeys.pairMAC(secret: proof.secret, transcript: hash)
            enqueue(["t": "pair.request", "proof": ["kind": proof.kind.rawValue, "mac": mac.base64URL]])
        }
        while !isStopped {
            let message = try await receive()
            switch message["t"] as? String {
            case "pair.pending":
                guard let ms = message["expiresInMs"] as? Int, ms > 0 else { throw WireError.malformed }
                event(.pending(keys.sas, ms))
            case "pair.result":
                guard message["approved"] as? Bool == true else { throw SignalError("denied") }
                event(.paired)
            case "session.ready":
                guard message["sessionId"] as? String == sessionID,
                      (message["agent"] as? Message)?["id"] as? String == pc.agentID,
                      let info = message["device"] as? Message, info["id"] as? String == device,
                      let permission = info["permission"] as? String, ["view", "control"].contains(permission)
                else { throw WireError.authentication }
                try Vault.remember(pc)
                event(.ready(permission == "control"))
            case "rtc.answer":
                guard let sdp = message["sdp"] as? String else { throw WireError.malformed }
                event(.picture(Self.pictureless(message)))
                event(.answer(sdp, try Self.videoSize(message)))
            case "cable.answer":
                event(.picture(Self.pictureless(message)))
                event(.cableAnswer(try Self.videoSize(message)))
                ping()
            case "cable.control":
                guard let inner = message["m"] as? Message else { throw WireError.malformed }
                if inner["t"] as? String == "pong" {
                    let elapsed = Self.now - (inner["t0"] as? Double ?? 0)
                    if (0...60_000).contains(elapsed) { event(.latency(Int(elapsed.rounded()))) }
                } else {
                    event(.control(inner))
                }
            case "session.permission":
                event(.permission(message["control"] as? Bool == true))
            case "link.usb":
                break
            case "device.rotated":
                guard let rotation = lock.withLock({ rotation }), message["deviceId"] as? String == Identity.id(rotation.publicKey.x963Representation)
                else { throw WireError.authentication }
                try Vault.rotate(rotation, for: pc)
                return "replaced"
            case "session.end", "session.close":
                return message["reason"] as? String ?? "user"
            default: throw WireError.malformed
            }
        }
        return "stopped"
    }

    static func pictureless(_ message: Message) -> Bool {
        (message["video"] as? Message)?["pictureless"] as? Bool ?? false
    }

    static func videoSize(_ message: Message) throws -> CGSize {
        guard let video = message["video"] as? Message,
              let width = video["width"] as? Int, let height = video["height"] as? Int,
              width > 0, height > 0 else { throw WireError.malformed }
        return CGSize(width: width, height: height)
    }
}

private extension Dictionary where Key == String, Value == Any {
    func bytes(_ field: String, _ count: Int) throws -> Data {
        guard let value = self[field] as? String else { throw WireError.malformed }
        return try Data(base64URL: value, length: count)
    }
}

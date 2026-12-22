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

@MainActor
final class Signaling {
    enum Event {
        case pending(String, Int), paired, ready(Bool), answer(String, CGSize), cableAnswer(CGSize)
        case video(Data), control(Message), permission(Bool), ended(String)
        /// Whether the PC sends no picture; comes just before the answer.
        case picture(Bool)
    }

    private let pc: PC
    let route: Route
    private let session: URLSession
    private let socket: URLSessionWebSocketTask
    private var state = SignalState()
    private var tx, rx: FrameCipher?
    private var epochStart = ContinuousClock.now
    private var sessionID = ""
    private var rotation: P256.Signing.PrivateKey?
    private var stopped = false
    /// Sends run strictly one after another: the frame sequence numbers must stay in order.
    private var outbox: Task<Void, Never>?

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

    func cancel() {
        stopped = true
        socket.cancel(with: .normalClosure, reason: nil)
        session.invalidateAndCancel()
        tx = nil
        rx = nil
    }

    func close() async {
        if state.phase == .ready {
            enqueue(["t": "session.close"])
            await outbox?.value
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

    private func receive(binary: ((Data) -> Void)? = nil) async throws -> Message {
        while !stopped {
            let text: String
            switch try await socket.receive() {
            case .string(let value): text = value
            case .data(let data):
                guard route.isCable, state.phase == .ready, let rx, let binary else { throw WireError.malformed }
                binary(try rx.openBinary(data))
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
            try state.receive(type)
            return message
        }
        throw CancellationError()
    }

    private func chain(_ work: @escaping @MainActor (Signaling) async throws -> Void) {
        let previous = outbox
        outbox = Task { [weak self] in
            await previous?.value
            guard let self, !self.stopped else { return }
            do { try await work(self) }
            catch { self.socket.cancel(with: .goingAway, reason: nil) }
        }
    }

    /// Queues one encrypted JSON message.
    func enqueue(_ message: Message) {
        chain { signaling in try await signaling.transmit(message) }
    }

    /// Queues one encrypted binary message (cable input and frame acknowledgements).
    func sendBinary(_ data: Data) {
        chain { signaling in
            guard let tx = signaling.tx else { return }
            let frame = try tx.sealBinary(data)
            let rekey = try signaling.rekeyIfNeeded()
            try await signaling.socket.send(.data(frame))
            if let rekey { try await signaling.write(rekey) }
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

    private func transmit(_ message: Message) async throws {
        guard let tx else { throw SignalError("protocol") }
        let frame = try JSONEncoder().encode(tx.seal(JSONSerialization.data(withJSONObject: message)))
        let rekey = try rekeyIfNeeded()
        try await write(frame)
        if let rekey { try await write(rekey) }
    }

    func offer(_ message: Message) throws {
        guard state.phase == .ready, ["rtc.offer", "cable.offer"].contains(message["t"] as? String ?? "")
        else { throw WireError.sequence }
        enqueue(message)
    }

    func rotate() throws {
        try state.receive("device.rotate")
        let key = P256.Signing.PrivateKey()
        let raw = key.publicKey.x963Representation
        var message = Data("Vision-Pro/1 rotate".utf8)
        for field in [Data(sessionID.utf8), raw] {
            withUnsafeBytes(of: UInt32(field.count).bigEndian) { message.append(contentsOf: $0) }
            message.append(field)
        }
        rotation = key
        let sig = try key.signature(for: message).rawRepresentation
        enqueue(["t": "device.rotate", "newPub": raw.base64URL, "sig": sig.base64URL])
    }

    func run(proof: PairProof?, event: @escaping (Event) -> Void) async throws {
        defer { cancel() }
        let known = try Vault.computers().first { $0.id == pc.id }
        guard known == nil ? proof != nil : known?.authority == pc.authority else { throw SignalError("pin") }
        let key = try Vault.identity(for: pc, pairing: proof != nil)
        let pub = key.publicKey.x963Representation
        let device = Identity.id(pub)
        socket.resume()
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
        tx = FrameCipher(keys: keys, direction: .c2s)
        rx = FrameCipher(keys: keys, direction: .s2c)
        if let proof {
            let mac = SessionKeys.pairMAC(secret: proof.secret, transcript: hash)
            enqueue(["t": "pair.request", "proof": ["kind": proof.kind.rawValue, "mac": mac.base64URL]])
        }
        while !stopped {
            let message = try await receive { event(.video($0)) }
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
            case "cable.control":
                guard let inner = message["m"] as? Message else { throw WireError.malformed }
                event(.control(inner))
            case "session.permission":
                event(.permission(message["control"] as? Bool == true))
            case "link.usb":
                break
            case "device.rotated":
                guard let rotation, message["deviceId"] as? String == Identity.id(rotation.publicKey.x963Representation)
                else { throw WireError.authentication }
                try Vault.rotate(rotation, for: pc)
                event(.ended("replaced"))
                return
            case "session.end", "session.close":
                event(.ended(message["reason"] as? String ?? "user"))
                return
            default: throw WireError.malformed
            }
        }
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

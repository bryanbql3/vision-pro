import CryptoKit
import Foundation

typealias Message = [String: Any]

struct PairProof {
    enum Kind: String { case code, qr }
    let kind: Kind
    let secret: String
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
        case (.ready, "rtc.answer"): break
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
        case pending(String, Int), paired, ready(Bool), answer(String, CGSize), ended(String)
    }

    private let pc: PC
    private let session: URLSession
    private let socket: URLSessionWebSocketTask
    private var state = SignalState()
    private var tx, rx: FrameCipher?
    private var epochStart = ContinuousClock.now
    private var sessionID = ""
    private var rotation: P256.Signing.PrivateKey?
    private var stopped = false
    private var sending = false
    private var nativeCode: String?
    private var nativeConfirmed = false

    init(pc: PC) throws {
        let endpoint = try pc.endpoint()
        self.pc = pc
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.tlsMinimumSupportedProtocolVersion = .TLSv13
        let client = URLSession(configuration: config, delegate: PinnedTLS(host: pc.host, authority: pc.authority), delegateQueue: nil)
        session = client
        socket = client.webSocketTask(with: endpoint)
        socket.maximumMessageSize = 65536
    }

    func cancel() {
        stopped = true
        socket.cancel(with: .normalClosure, reason: nil)
        session.invalidateAndCancel()
        tx = nil
        rx = nil
    }

    func close() async {
        if state.phase == .ready { try? await send(["t": "session.close"]) }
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
        while !stopped {
            guard case .string(let text) = try await socket.receive() else { throw WireError.malformed }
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

    private func send(_ message: Message) async throws {
        guard let tx, !sending else { throw SignalError("protocol") }
        sending = true
        defer { sending = false }
        var frames = [try tx.seal(JSONSerialization.data(withJSONObject: message))]
        if tx.sequence >= 50_000 || epochStart.duration(to: .now) >= .seconds(600) {
            guard tx.epoch < UInt32.max else { throw WireError.sequence }
            let next = tx.epoch + 1
            let rekey: Message = ["t": "rekey", "epoch": next]
            frames.append(try tx.seal(JSONSerialization.data(withJSONObject: rekey)))
            try tx.advance(to: next)
            epochStart = .now
        }
        for frame in frames { try await write(JSONEncoder().encode(frame)) }
    }

    func offer(_ message: Message) async throws {
        guard state.phase == .ready, message["t"] as? String == "rtc.offer" else { throw WireError.sequence }
        try await send(message)
    }

    func rotate() async throws {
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
        try await send(["t": "device.rotate", "newPub": raw.base64URL, "sig": sig.base64URL])
    }

    func confirmNative(_ entered: String) async throws {
        guard let nativeCode, state.phase == .pending, !nativeConfirmed else { throw SignalError("protocol") }
        guard entered == nativeCode else {
            cancel()
            throw SignalError("wrong_code")
        }
        nativeConfirmed = true
        try await send(["t": "pair.confirm"])
    }

    static func localCode(key: SymmetricKey, authority: Data) -> String {
        var hash = SHA256()
        hash.update(data: Data("Vision-Pro/1 local pairing".utf8))
        hash.update(data: key.withUnsafeBytes { Data($0) })
        hash.update(data: authority)
        let number = hash.finalize().prefix(8).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        return String(format: "%06d", Int32(number % 1_000_000))
    }

    func run(proof: PairProof?, native: Bool = false, event: (Event) -> Void) async throws {
        defer { cancel() }
        let known = try Vault.computers().first { $0.id == pc.id }
        guard known == nil ? (proof != nil || native) : known?.authority == pc.authority else { throw SignalError("pin") }
        let key = try Vault.identity(for: pc, pairing: proof != nil || native)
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
        let mode: Transcript.Mode = proof == nil && !native ? .auth : .pair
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
        if native {
            nativeCode = Self.localCode(key: keys.c2s, authority: pc.authority)
            try await send(["t": "pair.request", "native": true])
        } else if let proof {
            let mac = SessionKeys.pairMAC(secret: proof.secret, transcript: hash)
            try await send(["t": "pair.request", "proof": ["kind": proof.kind.rawValue, "mac": mac.base64URL]])
        }
        while !stopped {
            let message = try await receive()
            switch message["t"] as? String {
            case "pair.pending":
                guard let ms = message["expiresInMs"] as? Int, ms > 0 else { throw WireError.malformed }
                guard !native || message["native"] as? Bool == true else { throw SignalError("version") }
                event(.pending(native ? "" : keys.sas, ms))
            case "pair.result":
                guard message["approved"] as? Bool == true else { throw SignalError("denied") }
                event(.paired)
            case "session.ready":
                guard message["sessionId"] as? String == sessionID,
                      (message["agent"] as? Message)?["id"] as? String == pc.agentID,
                      let info = message["device"] as? Message, info["id"] as? String == device,
                      let permission = info["permission"] as? String, ["view", "control"].contains(permission)
                else { throw WireError.authentication }
                guard !native || nativeConfirmed else { throw WireError.authentication }
                try Vault.remember(pc)
                event(.ready(permission == "control"))
            case "rtc.answer":
                guard let sdp = message["sdp"] as? String else { throw WireError.malformed }
                guard let video = message["video"] as? Message,
                      let width = video["width"] as? Int, let height = video["height"] as? Int,
                      width > 0, height > 0 else { throw WireError.malformed }
                event(.answer(sdp, CGSize(width: width, height: height)))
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
}

private extension Dictionary where Key == String, Value == Any {
    func bytes(_ field: String, _ count: Int) throws -> Data {
        guard let value = self[field] as? String else { throw WireError.malformed }
        return try Data(base64URL: value, length: count)
    }
}

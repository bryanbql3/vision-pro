import CryptoKit
import Foundation

enum WireError: LocalizedError {
    case malformed, authentication, sequence, size

    var errorDescription: String? {
        let french = UserDefaults.standard.string(forKey: "language") != "en"
        switch self {
        case .malformed: return french ? "Données du protocole invalides." : "Invalid protocol data."
        case .authentication: return french ? "Échec de l’authentification." : "Authentication failed."
        case .sequence: return french ? "Trame répétée ou hors séquence." : "Repeated or out-of-order frame."
        case .size: return french ? "Trame trop grande." : "Frame too large."
        }
    }
}

extension Data {
    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    init(base64URL value: String, length: Int? = nil) throws {
        let encoded = value.replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let padding = String(repeating: "=", count: (4 - encoded.utf8.count % 4) % 4)
        guard let bytes = Data(base64Encoded: encoded + padding),
              length == nil || length == bytes.count, bytes.base64URL == value else {
            throw WireError.malformed
        }
        self = bytes
    }
}

private func bigEndian<T: FixedWidthInteger>(_ number: T) -> Data {
    withUnsafeBytes(of: number.bigEndian) { Data($0) }
}

private func label(_ name: String) -> Data { Data(("Vision-Pro/1 " + name).utf8) }

private func hashFields(_ domain: String, _ fields: [Data]) throws -> Data {
    var hash = SHA256()
    hash.update(data: label(domain))
    for field in fields {
        guard let size = UInt32(exactly: field.count) else { throw WireError.size }
        hash.update(data: bigEndian(size))
        hash.update(data: field)
    }
    return Data(hash.finalize())
}

struct Transcript {
    enum Mode: String { case pair, auth }
    let agentId: String
    let agentPub, commit: Data
    let mode: Mode
    let clientEph, clientNonce: Data
    let deviceId: String
    let devicePub: Data
    let deviceName, deviceKind: String
    let serverEph, serverNonce: Data

    static func commitment(ephemeral: Data, nonce: Data) throws -> Data {
        try hashFields("commit", [ephemeral, nonce])
    }

    func digest() throws -> Data {
        try hashFields("transcript", [
            Data(agentId.utf8), agentPub, commit, Data(mode.rawValue.utf8),
            clientEph, clientNonce, Data(deviceId.utf8), devicePub,
            Data(deviceName.utf8), Data(deviceKind.utf8), serverEph, serverNonce
        ])
    }
}

enum Identity {
    enum Role: String { case agent, device }

    static func fingerprint(_ publicKey: Data) -> String {
        Data(SHA256.hash(data: publicKey)).base64URL
    }

    static func id(_ publicKey: Data) -> String {
        Data(SHA256.hash(data: publicKey).prefix(16)).base64URL
    }

    static func sign(_ transcript: Data, as role: Role, using key: P256.Signing.PrivateKey) throws -> Data {
        try key.signature(for: label(role.rawValue) + transcript).rawRepresentation
    }

    static func verify(_ signature: Data, transcript: Data, role: Role, publicKey: Data) -> Bool {
        guard publicKey.count == 65, publicKey.first == 4, signature.count == 64,
              let key = try? P256.Signing.PublicKey(x963Representation: publicKey),
              let proof = try? P256.Signing.ECDSASignature(rawRepresentation: signature) else { return false }
        return key.isValidSignature(proof, for: label(role.rawValue) + transcript)
    }
}

struct SessionKeys {
    let c2s, s2c: SymmetricKey
    let sas, sessionId: String

    static func agree(using key: P256.KeyAgreement.PrivateKey, peer: Data, transcript: Data) throws -> Self {
        guard peer.count == 65, peer.first == 4 else { throw WireError.malformed }
        do {
            let other = try P256.KeyAgreement.PublicKey(x963Representation: peer)
            let shared = try key.sharedSecretFromKeyAgreement(with: other)
            return shared.withUnsafeBytes { Self(shared: SymmetricKey(data: $0), transcript: transcript) }
        } catch { throw WireError.malformed }
    }

    init(shared: SymmetricKey, transcript: Data) {
        func derive(_ name: String, _ count: Int) -> SymmetricKey {
            HKDF<SHA256>.deriveKey(inputKeyMaterial: shared, salt: transcript,
                                   info: label(name), outputByteCount: count)
        }
        c2s = derive("c2s", 32)
        s2c = derive("s2c", 32)
        let value = derive("sas", 8).withUnsafeBytes { bytes in
            bytes.reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        }
        sas = String(format: "%06d", Int32(value % 1_000_000))
        sessionId = derive("session-id", 16).withUnsafeBytes { Data($0).base64URL }
    }

    static func nextEpoch(_ key: SymmetricKey) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: key, salt: Data(), info: label("rekey"), outputByteCount: 32)
    }

    static func pairMAC(secret: String, transcript: Data) -> Data {
        let digest = SHA256.hash(data: label("pair-secret") + Data(secret.utf8))
        return Data(HMAC<SHA256>.authenticationCode(for: transcript, using: SymmetricKey(data: Data(digest))))
    }
}

struct EncryptedFrame: Codable, Equatable {
    let t: String
    let e: UInt32
    let s: UInt64
    let d: String
}

final class FrameCipher {
    enum Direction: UInt32 { case c2s = 1, s2c = 2 }
    private let direction: Direction
    private var key: SymmetricKey
    private(set) var epoch: UInt32 = 0
    private(set) var sequence: UInt64 = 0
    private static let limit = 64 * 1024
    /// A video keyframe at high quality is far larger than a JSON message.
    private static let videoLimit = 8 * 1024 * 1024

    init(keys: SessionKeys, direction: Direction) {
        self.direction = direction
        key = direction == .c2s ? keys.c2s : keys.s2c
    }

    private func parameters() throws -> (AES.GCM.Nonce, Data) {
        guard sequence < UInt64.max else { throw WireError.sequence }
        let dir = bigEndian(direction.rawValue)
        let seq = bigEndian(sequence)
        return (try AES.GCM.Nonce(data: dir + seq), label("frame") + dir + bigEndian(epoch) + seq)
    }

    func seal(_ bytes: Data) throws -> EncryptedFrame {
        guard bytes.count <= Self.limit else { throw WireError.size }
        let (nonce, aad) = try parameters()
        let box = try AES.GCM.seal(bytes, using: key, nonce: nonce, authenticating: aad)
        let frame = EncryptedFrame(t: "enc", e: epoch, s: sequence, d: (box.ciphertext + box.tag).base64URL)
        sequence += 1
        return frame
    }

    func open(_ frame: EncryptedFrame) throws -> Data {
        guard frame.t == "enc" else { throw WireError.malformed }
        guard frame.e == epoch, frame.s == sequence else { throw WireError.sequence }
        guard frame.d.utf8.count <= Self.limit * 4 / 3 + 32 else { throw WireError.size }
        let bytes = try Data(base64URL: frame.d)
        guard bytes.count >= 16 else { throw WireError.malformed }
        guard bytes.count <= Self.limit + 16 else { throw WireError.size }
        let (nonce, aad) = try parameters()
        do {
            let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: bytes.dropLast(16), tag: bytes.suffix(16))
            let plain = try AES.GCM.open(box, using: key, authenticating: aad)
            sequence += 1
            return plain
        } catch { throw WireError.authentication }
    }

    /// Binary messages (video, input on the cable): "VB", epoch, sequence, ciphertext and tag.
    /// They share the key and sequence counter of the JSON frames.
    func sealBinary(_ bytes: Data) throws -> Data {
        guard bytes.count <= Self.limit else { throw WireError.size }
        let (nonce, aad) = try parameters()
        let box = try AES.GCM.seal(bytes, using: key, nonce: nonce, authenticating: aad)
        var frame = Data("VB".utf8)
        withUnsafeBytes(of: epoch.bigEndian) { frame.append(contentsOf: $0) }
        withUnsafeBytes(of: sequence.bigEndian) { frame.append(contentsOf: $0) }
        frame.append(box.ciphertext)
        frame.append(box.tag)
        sequence += 1
        return frame
    }

    func openBinary(_ input: Data) throws -> Data {
        let frame = Data(input)
        guard frame.count >= 30, frame.count <= Self.videoLimit + 30, frame.starts(with: Data("VB".utf8))
        else { throw WireError.malformed }
        func number(_ range: Range<Int>) -> UInt64 {
            frame.subdata(in: range).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        }
        guard number(2..<6) == UInt64(epoch), number(6..<14) == sequence else { throw WireError.sequence }
        let (nonce, aad) = try parameters()
        do {
            let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: frame.subdata(in: 14..<(frame.count - 16)),
                                            tag: frame.suffix(16))
            let plain = try AES.GCM.open(box, using: key, authenticating: aad)
            sequence += 1
            return plain
        } catch { throw WireError.authentication }
    }

    func advance(to next: UInt32) throws {
        guard epoch < UInt32.max, next == epoch + 1 else { throw WireError.sequence }
        key = SessionKeys.nextEpoch(key)
        epoch = next
        sequence = 0
    }
}

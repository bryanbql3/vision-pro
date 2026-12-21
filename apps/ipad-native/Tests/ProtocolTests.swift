import CryptoKit
import XCTest
@testable import VisionPro

final class ProtocolTests: XCTestCase {
    private struct Vectors: Decodable {
        let commit, transcript, c2s, s2c, sas, sessionId, rekey, pairMac: String
        let frame: EncryptedFrame
    }

    private func fill(_ count: Int, _ byte: UInt8) -> Data { Data(repeating: byte, count: count) }

    func testAgentVectors() throws {
        let url = try XCTUnwrap(Bundle(for: ProtocolTests.self).url(forResource: "vectors", withExtension: "json"))
        let v = try JSONDecoder().decode(Vectors.self, from: Data(contentsOf: url))
        let server = fill(65, 5)
        let nonce = fill(32, 6)
        let commit = try Transcript.commitment(ephemeral: server, nonce: nonce)
        XCTAssertTrue(commit.base64URL == v.commit, "commit")
        let digest = try Transcript(
            agentId: String(repeating: "A", count: 22), agentPub: fill(65, 4), commit: commit,
            mode: .pair, clientEph: fill(65, 7), clientNonce: fill(32, 8),
            deviceId: String(repeating: "B", count: 22), devicePub: fill(65, 9),
            deviceName: "Bryan's iPad ✎", deviceKind: "ipad", serverEph: server, serverNonce: nonce
        ).digest()
        XCTAssertTrue(digest.base64URL == v.transcript, "transcript")
        let keys = SessionKeys(shared: SymmetricKey(data: fill(32, 42)), transcript: digest)
        func encoded(_ key: SymmetricKey) -> String { key.withUnsafeBytes { Data($0).base64URL } }
        XCTAssertTrue(encoded(keys.c2s) == v.c2s, "c2s")
        XCTAssertTrue(encoded(keys.s2c) == v.s2c, "s2c")
        XCTAssertTrue(keys.sas == v.sas, "sas")
        XCTAssertTrue(keys.sessionId == v.sessionId, "sessionId")
        XCTAssertTrue(encoded(SessionKeys.nextEpoch(keys.c2s)) == v.rekey, "rekey")
        let proof = SessionKeys.pairMAC(secret: "123456", transcript: digest)
        XCTAssertTrue(proof.base64URL == v.pairMac, "pairMac")
        let ping = Data(#"{"t":"ping","n":1}"#.utf8)
        let frame = try FrameCipher(keys: keys, direction: .c2s).seal(ping)
        XCTAssertTrue(frame == v.frame, "frame")
        let receiver = FrameCipher(keys: keys, direction: .c2s)
        XCTAssertTrue(try receiver.open(v.frame) == ping)
        XCTAssertThrowsError(try receiver.open(v.frame))
    }

    func testSignatureDomainsAndRawEncoding() throws {
        let key = P256.Signing.PrivateKey()
        let raw = key.publicKey.x963Representation
        let digest = fill(32, 5)
        let signature = try Identity.sign(digest, as: .agent, using: key)
        XCTAssertEqual(signature.count, 64)
        XCTAssertTrue(Identity.verify(signature, transcript: digest, role: .agent, publicKey: raw))
        XCTAssertFalse(Identity.verify(signature, transcript: digest, role: .device, publicKey: raw))
        XCTAssertFalse(Identity.verify(signature, transcript: fill(32, 6), role: .agent, publicKey: raw))
    }

    func testAgreementAndAuthenticatedSequence() throws {
        let a = P256.KeyAgreement.PrivateKey()
        let b = P256.KeyAgreement.PrivateKey()
        let digest = fill(32, 1)
        let left = try SessionKeys.agree(using: a, peer: b.publicKey.x963Representation, transcript: digest)
        let right = try SessionKeys.agree(using: b, peer: a.publicKey.x963Representation, transcript: digest)
        XCTAssertTrue(left.c2s == right.c2s && left.s2c == right.s2c)
        XCTAssertThrowsError(try SessionKeys.agree(using: a, peer: Data(), transcript: digest))
        let tx = FrameCipher(keys: left, direction: .s2c)
        let rx = FrameCipher(keys: right, direction: .s2c)
        let first = try tx.seal(Data([1]))
        let second = try tx.seal(Data([2]))
        XCTAssertThrowsError(try rx.open(second))
        var bytes = try Data(base64URL: first.d)
        bytes[0] ^= 1
        XCTAssertThrowsError(try rx.open(EncryptedFrame(t: "enc", e: 0, s: 0, d: bytes.base64URL)))
        XCTAssertEqual(try rx.open(first), Data([1]))
        XCTAssertEqual(try rx.open(second), Data([2]))
        XCTAssertThrowsError(try rx.advance(to: 2))
        try tx.advance(to: 1)
        try rx.advance(to: 1)
        XCTAssertThrowsError(try rx.open(first))
        XCTAssertEqual(try rx.open(tx.seal(Data([3]))), Data([3]))
    }

    func testCanonicalBase64URL() throws {
        XCTAssertEqual(try Data(base64URL: "-_8", length: 2), Data([251, 255]))
        for invalid in ["-_8=", "+/8", "-_9", "a", " "] {
            XCTAssertThrowsError(try Data(base64URL: invalid))
        }
        XCTAssertThrowsError(try Data(base64URL: "-_8", length: 3))
    }
}

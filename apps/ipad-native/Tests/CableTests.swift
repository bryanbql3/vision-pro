import CryptoKit
import Network
import XCTest
@testable import VisionPro

final class CableTests: XCTestCase {
    private var publicKey: Data { Data([4]) + Data(repeating: 7, count: 64) }

    private func preamble(id: String? = nil, version: Int = 1) throws -> Data {
        let fingerprint = Identity.fingerprint(publicKey)
        return try JSONSerialization.data(withJSONObject: [
            "vp": version, "id": id ?? Identity.id(publicKey), "name": "Atelier", "host": "vp-abc.local",
            "fp": fingerprint, "ca": Data(repeating: 1, count: 32).base64URL
        ] as [String: Any])
    }

    func testPreambleDescribesThePC() throws {
        let pc = try XCTUnwrap(CableBridge.computer(from: preamble()))
        XCTAssertEqual(pc.name, "Atelier")
        XCTAssertEqual(pc.host, "vp-abc.local")
        XCTAssertEqual(pc.agentID, Identity.id(publicKey))
    }

    func testForeignPreambleIsRefused() throws {
        XCTAssertNil(CableBridge.computer(from: try preamble(id: "x")))
        XCTAssertNil(CableBridge.computer(from: try preamble(version: 2)))
        XCTAssertNil(CableBridge.computer(from: Data("hello".utf8)))
    }

    func testRoutesPreferTheCableAndFallBackToWiFi() {
        XCTAssertEqual(ConnectionPreference.auto.routes(cable: 5000), [.cable(port: 5000), .network])
        XCTAssertEqual(ConnectionPreference.auto.routes(cable: nil), [.network])
        XCTAssertEqual(ConnectionPreference.cable.routes(cable: 5000), [.cable(port: 5000)])
        XCTAssertEqual(ConnectionPreference.cable.routes(cable: nil), [])
        XCTAssertEqual(ConnectionPreference.wifi.routes(cable: 5000), [.network])
    }

    func testTheCableTakesOverFromWiFi() {
        func decide(_ target: String?, _ route: Route?, pairing: Bool = false, automatic: Bool = true) -> CableArrival {
            CableArrival.decide(peer: "pc", target: target, route: route, pairing: pairing, automatic: automatic)
        }
        XCTAssertEqual(decide(nil, nil), .open)
        XCTAssertEqual(decide(nil, nil, automatic: false), .ignore)
        // The PC comes back on the cable while Wi-Fi is being tried, or in use.
        XCTAssertEqual(decide("pc", .network), .move)
        XCTAssertEqual(decide("pc", .network, pairing: true), .ignore)
        XCTAssertEqual(decide("pc", .cable(port: 5000)), .ignore)
        XCTAssertEqual(decide("pc", nil), .ignore)
        XCTAssertEqual(decide("other", .network), .ignore)
    }

    func testAnUnreachablePCIsGivenUpQuickly() {
        XCTAssertLessThanOrEqual(Signaling.reach(.cable(port: 1), pairing: false), .seconds(5))
        XCTAssertLessThanOrEqual(Signaling.reach(.network, pairing: false), .seconds(6))
        XCTAssertEqual(Signaling.reach(.network, pairing: true), .seconds(20))
    }

    func testAnnexBUnits() {
        let stream = Data([0, 0, 0, 1, 0x67, 1, 2, 0, 0, 1, 0x68, 3, 0, 0, 0, 1, 0x65, 4, 5])
        XCTAssertEqual(H264.units(stream), [Data([0x67, 1, 2]), Data([0x68, 3]), Data([0x65, 4, 5])])
        XCTAssertTrue(H264.units(Data([1, 2, 3])).isEmpty)
    }

    func testAStuckSurfaceIsNoticedAndGivenUp() {
        let start = ContinuousClock.now
        var backlog = FrameBacklog()
        backlog.arrived(Data([1]), at: start)
        backlog.arrived(Data([2]), at: start + .seconds(1))
        XCTAssertFalse(backlog.stuck(at: start + .seconds(1), after: .milliseconds(1500)))
        XCTAssertTrue(backlog.stuck(at: start + .seconds(2), after: .milliseconds(1500)))
        XCTAssertTrue(backlog.shown(Data([1])))
        XCTAssertFalse(backlog.stuck(at: start + .seconds(2), after: .milliseconds(1500)))
        XCTAssertEqual(backlog.giveUp(), [Data([2])])
        XCTAssertFalse(backlog.shown(Data([2])), "a late surface must not acknowledge twice")
        XCTAssertFalse(backlog.stuck(at: start + .seconds(9), after: .milliseconds(1500)))
    }

    /// Frames are taken and acknowledged while the interface is completely blocked.
    @MainActor
    func testFramesGoOnWhileTheInterfaceIsBlocked() {
        let screen = VideoScreen()
        let handled = DispatchSemaphore(value: 0)
        for _ in 0..<20 {
            screen.show(Data([0, 0, 0, 1, 0x41, 1, 2]), isKeyframe: false, keyframe: {}, done: { handled.signal() })
        }
        // This holds the main thread: nothing below can be waiting for it.
        for _ in 0..<20 { XCTAssertEqual(handled.wait(timeout: .now() + 3), .success) }
    }

    func testBinaryFramesShareTheSequence() throws {
        let keys = SessionKeys(shared: SymmetricKey(data: Data(repeating: 3, count: 32)),
                               transcript: Data(repeating: 4, count: 32))
        let sender = FrameCipher(keys: keys, direction: .c2s)
        let receiver = FrameCipher(keys: keys, direction: .c2s)
        _ = try receiver.open(sender.seal(Data("{}".utf8)))
        let frame = try sender.sealBinary(Data([1, 2, 3]))
        XCTAssertEqual(Array(frame.prefix(14)), [86, 66, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1])
        XCTAssertEqual(try receiver.openBinary(frame), Data([1, 2, 3]))
        XCTAssertThrowsError(try receiver.openBinary(frame), "replay")
        var tampered = try sender.sealBinary(Data([9]))
        tampered[tampered.count - 1] ^= 1
        XCTAssertThrowsError(try receiver.openBinary(tampered))
    }

    func testCableSessionMessagesAreAccepted() throws {
        var state = SignalState()
        for type in ["hello", "reveal", "session.ready", "cable.answer", "cable.control",
                     "session.permission", "link.usb", "session.end"] {
            try state.receive(type)
        }
        XCTAssertEqual(state.phase, .closed)
    }

    func testPencilModelFollowsWhatWasSeen() {
        XCTAssertEqual(PencilTraits([.used, .pressure, .squeeze]).model, "Apple Pencil Pro")
        XCTAssertNotEqual(PencilTraits([.used]).model, PencilTraits([.used, .pressure]).model)
    }

    /// The bridge end to end on loopback: a PC introduces itself, the app's client is spliced to it.
    @MainActor
    func testBridgeCarriesBytesBothWays() async throws {
        let bridge = CableBridge(tunnelPort: 47911)
        bridge.start()
        defer { bridge.stop() }
        try await waitUntil("local port") { bridge.proxyPort != nil }

        let pc = NWConnection(host: "127.0.0.1", port: 47911, using: .tcp)
        defer { pc.cancel() }
        try await connect(pc)
        try await send(pc, try preamble() + Data([0x0A]))
        try await waitUntil("PC introduction") { bridge.peer != nil }
        XCTAssertEqual(bridge.peer?.name, "Atelier")

        let port = try XCTUnwrap(bridge.proxyPort.flatMap { NWEndpoint.Port(rawValue: $0) })
        let client = NWConnection(host: "127.0.0.1", port: port, using: .tcp)
        defer { client.cancel() }
        try await connect(client)
        try await send(client, Data("ping".utf8))
        let upstream = try await receive(pc, 4)
        XCTAssertEqual(upstream, Data("ping".utf8))
        try await send(pc, Data("pong".utf8))
        let downstream = try await receive(client, 4)
        XCTAssertEqual(downstream, Data("pong".utf8))
    }

    /// The app's client may connect just before the PC has opened its tunnel, and the tunnel may be
    /// replaced: neither shows as an unplugged cable.
    @MainActor
    func testBridgeRidesThroughAShortCut() async throws {
        let bridge = CableBridge(tunnelPort: 47912)
        bridge.start()
        defer { bridge.stop() }
        try await waitUntil("local port") { bridge.proxyPort != nil }

        let port = try XCTUnwrap(bridge.proxyPort.flatMap { NWEndpoint.Port(rawValue: $0) })
        let client = NWConnection(host: "127.0.0.1", port: port, using: .tcp)
        defer { client.cancel() }
        try await connect(client)
        try await send(client, Data("ping".utf8))

        let pc = NWConnection(host: "127.0.0.1", port: 47912, using: .tcp)
        try await connect(pc)
        try await send(pc, try preamble() + Data([0x0A]))
        let upstream = try await receive(pc, 4)
        XCTAssertEqual(upstream, Data("ping".utf8))
        XCTAssertNotNil(bridge.peer)

        pc.cancel()
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertNotNil(bridge.peer, "a short cut is not an unplugged cable")
        let next = NWConnection(host: "127.0.0.1", port: 47912, using: .tcp)
        defer { next.cancel() }
        try await connect(next)
        try await send(next, try preamble() + Data([0x0A]))
        try await Task.sleep(for: .milliseconds(2500))
        XCTAssertNotNil(bridge.peer)
        next.cancel()
        try await waitUntil("real unplug") { bridge.peer == nil }
    }

    @MainActor
    private func waitUntil(_ step: String, _ condition: () -> Bool) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTFail("timed out waiting for the \(step)")
        throw CancellationError()
    }

    private func connect(_ connection: NWConnection) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.stateUpdateHandler = { [weak connection] state in
                switch state {
                case .ready:
                    connection?.stateUpdateHandler = nil
                    continuation.resume()
                case .failed(let error):
                    connection?.stateUpdateHandler = nil
                    continuation.resume(throwing: error)
                default: break
                }
            }
            connection.start(queue: .global())
        }
    }

    private func send(_ connection: NWConnection, _ data: Data) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            })
        }
    }

    private func receive(_ connection: NWConnection, _ count: Int) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            connection.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, _, error in
                if let data { continuation.resume(returning: data) }
                else { continuation.resume(throwing: error ?? NWError.posix(.ECONNRESET)) }
            }
        }
    }
}

import XCTest
@testable import VisionPro

final class SignalTests: XCTestCase {
    func testHandshakeOrder() throws {
        var state = SignalState()
        XCTAssertThrowsError(try state.receive("session.ready"))
        for type in ["hello", "reveal", "pair.pending", "pair.result", "session.ready", "rtc.answer",
                     "device.rotate", "device.rotated"] {
            try state.receive(type)
        }
        XCTAssertEqual(state.phase, .closed)
        XCTAssertThrowsError(try state.receive("hello"))
    }

    func testPinRequired() {
        let pc = PC(host: "pc.local", name: "PC", fingerprint: "", authority: Data())
        XCTAssertThrowsError(try pc.endpoint())
    }

    func testAuthAndDisconnect() throws {
        var state = SignalState()
        try state.receive("hello")
        XCTAssertThrowsError(try state.receive("hello"))
        try state.receive("reveal")
        try state.receive("session.ready")
        XCTAssertThrowsError(try state.receive("pair.pending"))
        try state.receive("session.end")
        XCTAssertThrowsError(try state.receive("rtc.answer"))
    }

    func testPairCannotSkipConfirmation() throws {
        var state = SignalState()
        for type in ["hello", "reveal", "pair.pending"] { try state.receive(type) }
        XCTAssertThrowsError(try state.receive("session.ready"))
        try state.receive("error")
        XCTAssertThrowsError(try state.receive("pair.result"))
    }

    func testMessages() {
        for code in ["version", "rate_limited", "locked_out", "unknown_device", "revoked",
                     "bad_signature", "pairing_disabled", "pairing_busy", "denied", "expired",
                     "not_local", "protocol", "internal"] {
            let error = SignalError(code)
            XCTAssertNotEqual(error.message(english: true), error.message(english: false))
        }
    }
}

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
}

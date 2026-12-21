import XCTest
@testable import VisionPro

final class InputTests: XCTestCase {
    func testLittleEndian() {
        var e = InputEncoder()
        XCTAssertEqual(e.move(CGPoint(x: 0.5, y: 2)), Data([1,0,0,0,0,0,0,63,0,0,128,63]))
        XCTAssertEqual(e.key(269, down: true), Data([5,0,1,0,13,1,1,0]))
        XCTAssertEqual(e.button(1, down: false, at: nil), Data([3,0,2,0,1,0,0,0,0,0,192,127,0,0,192,127]))
        XCTAssertEqual(e.pen(2, at: .zero, pressure: 1, tilt: CGPoint(x: -2.5, y: 94), twist: -1),
                       Data([7,0,3,0,2,0,254,90,0,0,0,0,0,0,0,0,0,0,128,63,103,1,0,0]))
        XCTAssertEqual(e.release(), Data([10,0,4,0]))
    }

    func testBounds() {
        var e = InputEncoder()
        XCTAssertEqual(e.text(String(repeating: "é", count: 257)).map { $0.count }, [518, 8])
        XCTAssertEqual(e.combo([1,2,3,4,5,6,7]).count, 18)
        XCTAssertEqual(e.wheel(.zero, at: nil).count, 20)
        let contact = Contact(id: 1, phase: 2, point: .zero, pressure: 1)
        XCTAssertEqual(e.touch(Array(repeating: contact, count: 11)).count, 168)
        XCTAssertNil(InputEncoder.cursor(Data()))
    }

    func testCursor() throws {
        var bytes = Data([64,0,1,0,0,0,128,63,0,0,0,63,2,1,0,0,1,0,0,0])
        let update = try XCTUnwrap(InputEncoder.cursor(bytes))
        XCTAssertEqual(update.point, CGPoint(x: 1, y: 0.5))
        XCTAssertEqual(update.shape, 258)
        XCTAssertTrue(update.visible)
        bytes[7] = 127
        XCTAssertNil(InputEncoder.cursor(bytes))
    }

    func testTextAndContactLayout() {
        var e = InputEncoder()
        XCTAssertEqual(e.text("Aé"), [Data([6,0,0,0,2,0,65,0,233,0])])
        let touch = Contact(id: 9, phase: 1, point: CGPoint(x: 0, y: 1), pressure: 0.5)
        XCTAssertEqual(e.touch([touch]), Data([8,0,1,0,1,0,0,0,9,1,0,0,0,0,0,0,0,0,128,63,0,0,0,63]))
        XCTAssertEqual(e.combo([17, 90]), Data([9,0,2,0,2,0,17,0,90,0]))
    }
}

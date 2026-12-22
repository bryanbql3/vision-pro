import XCTest
@testable import VisionPro

final class GestureTests: XCTestCase {
    private func fingers(_ count: Int) -> FingerGestures {
        var gestures = FingerGestures()
        for id in 0..<count { gestures.begin(id, at: CGPoint(x: 100 + id * 60, y: 100)) }
        return gestures
    }

    private func slide(_ count: Int, by delta: CGFloat) -> [Int: CGPoint] {
        Dictionary(uniqueKeysWithValues: (0..<count).map { ($0, CGPoint(x: CGFloat(100 + $0 * 60) + delta, y: 100)) })
    }

    func testOneFingerDragsABoxAndATapClicks() {
        var drag = fingers(1)
        XCTAssertEqual(drag.move(slide(1, by: 4)), [])
        XCTAssertEqual(drag.move(slide(1, by: 40)),
                       [.begin(.select, CGPoint(x: 100, y: 100)), .move(CGPoint(x: 140, y: 100))])
        XCTAssertEqual(drag.end(0), [.end(.select, CGPoint(x: 140, y: 100))])
        var tap = fingers(1)
        XCTAssertEqual(tap.end(0), [.click(CGPoint(x: 100, y: 100))])
    }

    func testTwoFingersMoveTheViewAndThreeTurnIt() {
        var two = fingers(2)
        XCTAssertEqual(two.move(slide(2, by: 30)).first, .begin(.pan, CGPoint(x: 130, y: 100)))
        var three = fingers(3)
        XCTAssertEqual(three.move(slide(3, by: 30)).first, .begin(.orbit, CGPoint(x: 160, y: 100)))
        // Lifting one finger ends the gesture; the others do nothing more.
        XCTAssertEqual(three.end(2), [.end(.orbit, CGPoint(x: 190, y: 100))])
        XCTAssertEqual(three.move(slide(2, by: 90)), [])
        XCTAssertEqual(three.end(0), [])
        XCTAssertEqual(three.end(1), [])
        XCTAssertTrue(three.isIdle)
    }

    func testAPanDeliveredOneFingerAtATimeIsNotAPinch() {
        var gestures = fingers(2)
        XCTAssertEqual(gestures.move([0: CGPoint(x: 112, y: 100)]), [])
        XCTAssertEqual(gestures.move([1: CGPoint(x: 172, y: 100)]).first, .begin(.pan, CGPoint(x: 130, y: 100)))
    }

    func testAPinchZooms() {
        var pinch = fingers(2)
        let apart = [0: CGPoint(x: 70, y: 100), 1: CGPoint(x: 190, y: 100)]
        XCTAssertEqual(pinch.move(apart), [])
        XCTAssertEqual(pinch.move([0: CGPoint(x: 20, y: 100), 1: CGPoint(x: 240, y: 100)]),
                       [.zoom(2, CGPoint(x: 130, y: 100))])
    }

    func testEachApplicationHasItsOwnNavigation() {
        XCTAssertEqual(FingerGestures.binding(.orbit, app: .blender).button, 2)
        XCTAssertEqual(FingerGestures.binding(.pan, app: .blender).keys, [16])
        XCTAssertEqual(FingerGestures.binding(.orbit, app: .maya).keys, [18])
        XCTAssertEqual(FingerGestures.binding(.orbit, app: .maya).button, 0)
        XCTAssertEqual(FingerGestures.binding(.select, app: .maya).keys, [])
    }
}

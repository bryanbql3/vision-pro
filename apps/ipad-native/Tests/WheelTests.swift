import XCTest
@testable import VisionPro

final class WheelTests: XCTestCase {
    func testTheForcedApplicationWinsOverTheDetectedOne() {
        XCTAssertEqual(CreativeApp.current(choice: "auto", detected: .zbrush), .zbrush)
        XCTAssertEqual(CreativeApp.current(choice: "maya", detected: .zbrush), .maya)
        XCTAssertEqual(CreativeApp.current(choice: "auto", detected: nil), .other)
    }

    func testEveryWheelHasEightSeats() {
        for app in CreativeApp.allCases {
            for page in WheelCatalog.pages(app: app, context: nil, brushes: []) {
                XCTAssertEqual(page.items.count, 8, page.id)
            }
        }
    }

    func testBlenderWheelFollowsTheMode() {
        let edit = WheelCatalog.pages(app: .blender, context: AppContext(mode: "EDIT_MESH"), brushes: [])
        XCTAssertEqual(edit.first?.id, "blender.edit")
        XCTAssertEqual(edit.first?.items.first?.action, .command("select", "VERT"))
        let sculpt = WheelCatalog.pages(app: .blender, context: AppContext(mode: "SCULPT"), brushes: ["Grab"])
        XCTAssertEqual(sculpt.first?.items, [WheelItem.brush("Grab")])
        // Without the add-on the same seats press keys.
        let plain = WheelCatalog.pages(app: .blender, context: nil, brushes: [])
        XCTAssertEqual(plain[1].items.first?.action, .keys([[49]]))
    }

    func testBrushesKeepTheirSeats() {
        XCTAssertEqual(BrushSlots.merge(["A", "B"], recent: ["C", "A"], count: 3), ["A", "B", "C"])
        // "B" has not been used for the longest time: the newcomer takes its seat.
        XCTAssertEqual(BrushSlots.merge(["A", "B", "C"], recent: ["D", "C", "A"], count: 3), ["A", "D", "C"])
    }

    func testSeatsAreFoundWhereTheyAreDrawn() {
        let center = CGPoint(x: 500, y: 400)
        for index in 0..<8 {
            let offset = WheelGeometry.offset(index, of: 8)
            let point = CGPoint(x: center.x + offset.width, y: center.y + offset.height)
            XCTAssertEqual(WheelGeometry.index(at: point, center: center, count: 8), index)
        }
        XCTAssertNil(WheelGeometry.index(at: center, center: center, count: 8))
        XCTAssertEqual(WheelGeometry.clamp(.zero, in: CGSize(width: 1000, height: 800)),
                       CGPoint(x: WheelGeometry.extent, y: WheelGeometry.extent))
    }

    func testCustomShortcutsSurviveEncoding() throws {
        let item = WheelItem.typed("Standard", "BST")
        XCTAssertEqual(item.action, .keys([[66], [83], [84]]))
        let data = try JSONEncoder().encode(["zbrush.brushes.0": item])
        XCTAssertEqual(try JSONDecoder().decode([String: WheelItem].self, from: data)["zbrush.brushes.0"], item)
    }

    func testRedoMatchesTheApplication() {
        XCTAssertEqual(CreativeApp.blender.redoKeys, [17, 16, 90])
        XCTAssertEqual(CreativeApp.maya.redoKeys, [17, 89])
    }
}

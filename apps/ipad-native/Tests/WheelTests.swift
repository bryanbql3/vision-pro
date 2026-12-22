import XCTest
@testable import VisionPro

final class WheelTests: XCTestCase {
    func testTheForcedApplicationWinsOverTheDetectedOne() {
        XCTAssertEqual(CreativeApp.current(choice: "auto", detected: .zbrush), .zbrush)
        XCTAssertEqual(CreativeApp.current(choice: "maya", detected: .zbrush), .maya)
        XCTAssertEqual(CreativeApp.current(choice: "auto", detected: nil), .other)
    }

    private let apps: [CreativeApp] = [.blender, .maya, .zbrush, .photoshop]

    func testThereIsNoRingOutsideTheSupportedApplications() {
        XCTAssertNil(WheelCatalog.menu(app: .other, context: nil, brushes: []))
    }

    func testEverySectionExistsAndRootsHaveEightSeats() throws {
        for app in apps {
            for context in [nil, AppContext(mode: "EDIT_MESH")] {
                let menu = try XCTUnwrap(WheelCatalog.menu(app: app, context: context, brushes: []))
                XCTAssertEqual(menu.pages[menu.start[0]]?.items.count, 8)
                for page in menu.pages.values {
                    XCTAssertLessThanOrEqual(page.items.count, 8, page.id)
                    for item in page.items where item.opens != nil {
                        XCTAssertNotNil(menu.pages[item.opens ?? ""], item.label)
                    }
                }
            }
        }
    }

    func testTransformAndDeleteKeepTheirSeats() throws {
        for (app, id) in [(CreativeApp.blender, "blender.edit"), (.maya, "maya.components"), (.zbrush, "zbrush.root")] {
            let menu = try XCTUnwrap(WheelCatalog.menu(app: app, context: nil, brushes: []))
            let root = try XCTUnwrap(menu.pages[menu.start[0]])
            let section = try XCTUnwrap(menu.pages[id])
            for seat in [2, 4, 6] { XCTAssertEqual(root.items[seat], section.items[seat], id) }
        }
    }

    func testBlenderRingFollowsTheModeAndGoesBack() throws {
        let menu = try XCTUnwrap(WheelCatalog.menu(app: .blender, context: AppContext(mode: "EDIT_MESH"), brushes: []))
        XCTAssertEqual(menu.start, ["blender.object", "blender.edit"])
        var wheel = WheelState(center: .zero, path: menu.start)
        XCTAssertEqual(wheel.back(in: menu), .command("mode", "OBJECT"))
        XCTAssertEqual(wheel.path, ["blender.object"])
        XCTAssertNil(wheel.back(in: menu))
        let sculpt = try XCTUnwrap(WheelCatalog.menu(app: .blender, context: AppContext(mode: "SCULPT"), brushes: ["Grab"]))
        XCTAssertEqual(sculpt.pages["blender.sculpt"]?.items, [WheelItem.brush("Grab")])
    }

    func testAModeReportDoesNotCloseASubSection() throws {
        let edit = try XCTUnwrap(WheelCatalog.menu(app: .blender, context: AppContext(mode: "EDIT_MESH"), brushes: []))
        var wheel = WheelState(center: .zero, path: ["blender.object", "blender.edit", "blender.model"])
        wheel.align(with: edit)
        XCTAssertEqual(wheel.path.last, "blender.model")
        let object = try XCTUnwrap(WheelCatalog.menu(app: .blender, context: AppContext(mode: "OBJECT"), brushes: []))
        wheel.align(with: object)
        XCTAssertEqual(wheel.path, ["blender.object"])
    }

    func testBrushesKeepTheirSeats() {
        XCTAssertEqual(BrushSlots.merge(["A", "B"], recent: ["C", "A"], count: 3), ["A", "B", "C"])
        // "B" has not been used for the longest time: the newcomer takes its seat.
        XCTAssertEqual(BrushSlots.merge(["A", "B", "C"], recent: ["D", "C", "A"], count: 3), ["A", "D", "C"])
    }

    func testTheDirectionChoosesTheSeat() {
        let center = CGPoint(x: 500, y: 400)
        for index in 0..<8 {
            let offset = WheelGeometry.offset(index, of: 8)
            let near = CGPoint(x: center.x + offset.width * 0.6, y: center.y + offset.height * 0.6)
            XCTAssertEqual(WheelGeometry.target(at: near, center: center, count: 8), .seat(index))
        }
        XCTAssertEqual(WheelGeometry.target(at: center, center: center, count: 8), .hub)
        XCTAssertEqual(WheelGeometry.target(at: .zero, center: center, count: 8), .outside)
        XCTAssertEqual(WheelGeometry.clamp(.zero, in: CGSize(width: 1000, height: 800)),
                       CGPoint(x: WheelGeometry.extent, y: WheelGeometry.extent))
    }

    func testCustomShortcutsSurviveEncoding() throws {
        let item = WheelItem.typed("Standard", "paintbrush.pointed", "BST")
        XCTAssertEqual(item.action, .keys([[66], [83], [84]]))
        let data = try JSONEncoder().encode(["zbrush.brushes.0": item])
        XCTAssertEqual(try JSONDecoder().decode([String: WheelItem].self, from: data)["zbrush.brushes.0"], item)
    }

    func testRedoMatchesTheApplication() {
        XCTAssertEqual(CreativeApp.blender.redoKeys, [17, 16, 90])
        XCTAssertEqual(CreativeApp.maya.redoKeys, [17, 89])
    }
}

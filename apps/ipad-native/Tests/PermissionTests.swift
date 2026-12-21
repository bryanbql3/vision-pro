import XCTest

final class PermissionTests: XCTestCase {
    func testAppPermissions() throws {
        let info = try XCTUnwrap(Bundle.main.infoDictionary)
        for key in ["NSCameraUsageDescription", "NSLocalNetworkUsageDescription"] {
            XCTAssertFalse(try XCTUnwrap(info[key] as? String).isEmpty)
        }
        XCTAssertEqual(info["NSBonjourServices"] as? [String], ["_vision-pro._tcp"])
        let ats = try XCTUnwrap(info["NSAppTransportSecurity"] as? [String: Any])
        XCTAssertTrue(ats["NSAllowsLocalNetworking"] as? Bool == true)
        XCTAssertNil(ats["NSAllowsArbitraryLoads"])
        XCTAssertTrue(info["UIApplicationSupportsIndirectInputEvents"] as? Bool == true)
        let icons = try XCTUnwrap(info["CFBundleIcons"] as? [String: Any])
        XCTAssertNotNil(icons["CFBundlePrimaryIcon"])
    }
}

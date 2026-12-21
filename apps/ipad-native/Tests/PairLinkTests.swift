import XCTest
@testable import VisionPro

final class PairLinkTests: XCTestCase {
    func testQR() throws {
        let digest = Data(repeating: 3, count: 32)
        let token = String(repeating: "a", count: 22)
        let raw = "https://pc.local:47800/#/pair?a=\(digest.prefix(16).base64URL)&fp=\(digest.base64URL)&t=\(token)&n=PC+%C3%A9"
        let link = try PairLink(raw)
        XCTAssertTrue(link.name == "PC é" && link.token == token)
        for (key, bad) in [("https", "http"), ("47800", "47801"), ("pc.local", "example.org"),
                           (token, "short"), ("?a=", "?a=x"), ("&n=", "&t=")] {
            XCTAssertThrowsError(try PairLink(raw.replacingOccurrences(of: key, with: bad)))
        }
    }

    func testAuthority() throws {
        let text = Array(repeating: "FF", count: 32).joined(separator: ":")
        XCTAssertEqual(try Enrollment.hex(text, count: 32).count, 32)
        XCTAssertThrowsError(try Enrollment.hex("FF", count: 32))
    }
}

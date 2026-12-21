import XCTest
@testable import VisionPro

final class VideoTests: XCTestCase {
    func testCodecOrder() {
        let sdp = "m=video 9 UDP/TLS/RTP/SAVPF 96 97\r\na=rtpmap:96 AV1/90000\r\na=rtpmap:97 H264/90000\r\n"
        XCTAssertTrue(VideoSDP.prioritize(sdp).contains("SAVPF 97 96"))
        XCTAssertEqual(VideoSDP.codecs(sdp).compactMap { $0["codec"] as? String }, ["h264", "av1"])
    }

    func testNativeOffer() async throws {
        let media = try Stream(allowed: false)
        defer { media.close() }
        let sdp = try await media.makeOffer().sdp
        XCTAssertTrue(sdp.contains("m=application "))
        XCTAssertTrue(sdp.contains("a=recvonly"))
        XCTAssertTrue(VideoSDP.codecs(sdp).contains { $0["codec"] as? String == "h264" })
    }
}

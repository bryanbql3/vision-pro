import SwiftUI
import WebRTC

enum VideoSDP {
    static func prioritize(_ sdp: String) -> String {
        var lines = sdp.components(separatedBy: "\r\n")
        guard let index = lines.firstIndex(where: { $0.hasPrefix("m=video ") }) else { return sdp }
        let h264 = Set(lines.compactMap { line -> String? in
            guard line.hasPrefix("a=rtpmap:"), line.uppercased().contains(" H264/") else { return nil }
            return line.dropFirst(9).split(separator: " ").first.map(String.init)
        })
        let fields = lines[index].components(separatedBy: " ")
        let payloads = fields.dropFirst(3)
        lines[index] = (Array(fields.prefix(3)) + payloads.filter { h264.contains($0) }
                        + payloads.filter { !h264.contains($0) }).joined(separator: " ")
        return lines.joined(separator: "\r\n")
    }

    static func codecs(_ sdp: String) -> [Message] {
        let lines = sdp.uppercased().components(separatedBy: "\r\n").filter { $0.hasPrefix("A=RTPMAP:") }
        return [("H264", "h264"), ("H265", "hevc"), ("AV1", "av1")].compactMap { codec in
            guard lines.contains(where: { $0.contains(" " + codec.0 + "/") }) else { return nil }
            return ["codec": codec.1, "powerEfficient": false]
        }
    }
}

final class Stream: NSObject, RTCDataChannelDelegate {
    private static let factory: RTCPeerConnectionFactory = {
        RTCInitializeSSL()
        return RTCPeerConnectionFactory(encoderFactory: RTCDefaultVideoEncoderFactory(),
                                        decoderFactory: RTCDefaultVideoDecoderFactory())
    }()
    private let peer: RTCPeerConnection
    private let control, reliable, realtime: RTCDataChannel
    private let video: RTCRtpTransceiver
    private(set) var allowed: Bool
    var onCursor: ((Data) -> Void)?
    var onFailure: (() -> Void)?

    init(allowed: Bool) throws {
        self.allowed = allowed
        let config = RTCConfiguration()
        config.sdpSemantics = .unifiedPlan
        config.bundlePolicy = .maxBundle
        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        let receive = RTCRtpTransceiverInit()
        receive.direction = .recvOnly
        let ordered = RTCDataChannelConfiguration()
        ordered.isOrdered = true
        let fast = RTCDataChannelConfiguration()
        fast.isOrdered = false
        fast.maxRetransmits = 0
        guard let pc = Self.factory.peerConnection(with: config, constraints: constraints, delegate: nil),
              let track = pc.addTransceiver(of: .video, init: receive),
              let ctl = pc.dataChannel(forLabel: "vp-control", configuration: ordered),
              let input = pc.dataChannel(forLabel: "vp-input", configuration: ordered),
              let rt = pc.dataChannel(forLabel: "vp-input-rt", configuration: fast)
        else { throw SignalError("media") }
        peer = pc
        video = track
        control = ctl
        reliable = input
        realtime = rt
        super.init()
        ctl.delegate = self
        rt.delegate = self
    }

    func makeOffer() async throws -> RTCSessionDescription {
        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        let description: RTCSessionDescription = try await withCheckedThrowingContinuation { continuation in
            peer.offer(for: constraints) { offer, _ in
                if let offer { continuation.resume(returning: offer) }
                else { continuation.resume(throwing: SignalError("media")) }
            }
        }
        return RTCSessionDescription(type: .offer, sdp: VideoSDP.prioritize(description.sdp))
    }

    @MainActor
    func start(_ signal: Signaling) async throws {
        let offer = try await makeOffer()
        try Task.checkCancellation()
        try await peer.setLocalDescription(offer)
        for _ in 0..<100 {
            if peer.iceGatheringState == .complete { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        guard let sdp = peer.localDescription?.sdp, sdp.contains("a=candidate:"), sdp.utf8.count <= 48000
        else { throw SignalError("media") }
        let screen = UIScreen.main
        let bounds = screen.bounds.size
        let profile = UserDefaults.standard.string(forKey: "quality") ?? "low-latency"
        let settings = ["profile": profile, "resolution": "auto", "fps": "auto", "bitrate": "auto", "codec": "auto"]
        let display = ["width": min(8192, Int(bounds.width * screen.scale)),
                       "height": min(8192, Int(bounds.height * screen.scale)),
                       "refreshHz": screen.maximumFramesPerSecond]
        try await signal.offer(["t": "rtc.offer", "sdp": sdp, "video": settings,
                                "display": display, "codecs": VideoSDP.codecs(sdp)])
    }

    func answer(_ sdp: String) async throws -> RTCVideoTrack {
        try await peer.setRemoteDescription(RTCSessionDescription(type: .answer, sdp: sdp))
        guard let track = video.receiver.track as? RTCVideoTrack else { throw SignalError("media") }
        return track
    }

    func input(_ data: Data, fast: Bool) {
        let channel = fast ? realtime : reliable
        guard allowed, channel.readyState == .open else { return }
        if !channel.sendData(RTCDataBuffer(data: data, isBinary: true)), !fast { onFailure?() }
    }

    func command(_ message: Message) {
        guard control.readyState == .open, let bytes = try? JSONSerialization.data(withJSONObject: message) else { return }
        control.sendData(RTCDataBuffer(data: bytes, isBinary: false))
    }

    func dataChannelDidChangeState(_ dataChannel: RTCDataChannel) {
        if dataChannel.readyState == .closed {
            DispatchQueue.main.async { [weak self] in self?.onFailure?() }
        }
    }

    func dataChannel(_ dataChannel: RTCDataChannel, didReceiveMessageWith buffer: RTCDataBuffer) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if dataChannel.label == "vp-input-rt", buffer.isBinary {
                self.onCursor?(buffer.data)
            } else if dataChannel.label == "vp-control", !buffer.isBinary,
                      let obj = try? JSONSerialization.jsonObject(with: buffer.data) as? Message,
                      obj["t"] as? String == "permission" {
                self.allowed = obj["control"] as? Bool == true
            }
        }
    }

    func close() {
        onFailure = nil
        onCursor = nil
        peer.close()
    }
}

struct VideoSurface: UIViewRepresentable {
    let track: RTCVideoTrack

    func makeCoordinator() -> RTCVideoTrack { track }

    func makeUIView(context: Context) -> RTCMTLVideoView {
        let view = RTCMTLVideoView(frame: .zero)
        view.videoContentMode = .scaleAspectFit
        track.add(view)
        return view
    }

    func updateUIView(_ uiView: RTCMTLVideoView, context: Context) {}

    static func dismantleUIView(_ uiView: RTCMTLVideoView, coordinator: RTCVideoTrack) {
        coordinator.remove(uiView)
    }
}

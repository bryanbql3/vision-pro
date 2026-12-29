import AVFoundation
import CoreMedia
import SwiftUI

/// H.264 Annex B access units, as produced by the PC encoder.
enum H264 {
    /// Splits an access unit at its start codes.
    static func units(_ data: Data) -> [Data] {
        data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) -> [Data] in
            var starts: [(code: Int, body: Int)] = []
            var index = 2
            // The third byte of a start code is 1: anything larger rules out three positions at once.
            while index < bytes.count {
                let byte = bytes[index]
                if byte > 1 {
                    index += 3
                } else if byte == 1 {
                    if bytes[index - 1] == 0, bytes[index - 2] == 0 {
                        starts.append((index > 2 && bytes[index - 3] == 0 ? index - 3 : index - 2, index + 1))
                    }
                    index += 3
                } else {
                    index += 1
                }
            }
            return starts.enumerated().compactMap { position, start in
                let end = position + 1 < starts.count ? starts[position + 1].code : bytes.count
                return end > start.body ? Data(bytes[start.body..<end]) : nil
            }
        }
    }

    static func format(sps: Data, pps: Data) -> CMVideoFormatDescription? {
        var format: CMVideoFormatDescription?
        let status = sps.withUnsafeBytes { spsBytes in
            pps.withUnsafeBytes { ppsBytes -> OSStatus in
                guard let first = spsBytes.bindMemory(to: UInt8.self).baseAddress,
                      let second = ppsBytes.bindMemory(to: UInt8.self).baseAddress else { return -1 }
                let pointers = [first, second]
                let sizes = [sps.count, pps.count]
                return CMVideoFormatDescriptionCreateFromH264ParameterSets(
                    allocator: kCFAllocatorDefault, parameterSetCount: 2, parameterSetPointers: pointers,
                    parameterSetSizes: sizes, nalUnitHeaderLength: 4, formatDescriptionOut: &format)
            }
        }
        return status == noErr ? format : nil
    }

    /// One sample in the length-prefixed layout VideoToolbox expects, shown as soon as decoded.
    static func sample(_ units: [Data], format: CMVideoFormatDescription) -> CMSampleBuffer? {
        var payload = Data()
        for unit in units {
            withUnsafeBytes(of: UInt32(unit.count).bigEndian) { payload.append(contentsOf: $0) }
            payload.append(unit)
        }
        guard !payload.isEmpty else { return nil }
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: payload.count,
            blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0,
            dataLength: payload.count, flags: kCMBlockBufferAssureMemoryNowFlag,
            blockBufferOut: &block) == kCMBlockBufferNoErr, let block else { return nil }
        let copied = payload.withUnsafeBytes { bytes -> OSStatus in
            guard let base = bytes.baseAddress else { return -1 }
            return CMBlockBufferReplaceDataBytes(with: base, blockBuffer: block, offsetIntoDestination: 0,
                                                 dataLength: payload.count)
        }
        guard copied == kCMBlockBufferNoErr else { return nil }
        var sample: CMSampleBuffer?
        var size = payload.count
        guard CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format, sampleCount: 1,
            sampleTimingEntryCount: 0, sampleTimingArray: nil, sampleSizeEntryCount: 1,
            sampleSizeArray: &size, sampleBufferOut: &sample) == noErr, let sample else { return nil }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true),
           CFArrayGetCount(attachments) > 0 {
            let first = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(first,
                                 Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        return sample
    }
}

/// Video and input over the cable: frames arrive inside the encrypted session.
@MainActor
final class CableStream: MediaLink {
    nonisolated static let videoHeader = 8
    private(set) var allowed: Bool
    var onCursor: ((Data) -> Void)?
    var onControl: ((Message) -> Void)?
    let layer = AVSampleBufferDisplayLayer()
    private weak var signal: Signaling?
    private var format: CMVideoFormatDescription?
    private var waitingForKeyframe = true
    private var asked = ContinuousClock.now

    init(allowed: Bool, signal: Signaling) {
        self.allowed = allowed
        self.signal = signal
        layer.videoGravity = .resizeAspect
    }

    /// Asks the PC to start encoding for this screen.
    func start() throws {
        waitingForKeyframe = true
        asked = .now
        layer.sampleBufferRenderer.flush()
        try signal?.offer(StreamOffer.message(type: "cable.offer"))
    }

    func input(_ data: Data, fast: Bool) {
        guard allowed else { return }
        signal?.sendBinary(Data([3]) + data)
    }

    func command(_ message: Message) {
        signal?.enqueue(["t": "cable.control", "m": message])
    }

    func control(_ message: Message) {
        if message["t"] as? String == "permission" { allowed = message["control"] as? Bool == true }
        onControl?(message)
    }

    func setAllowed(_ value: Bool) { allowed = value }

    /// One decrypted binary message from the PC.
    func receive(_ message: Data) {
        let data = Data(message)
        switch data.first {
        case 1 where data.count > Self.videoHeader:
            show(data.subdata(in: Self.videoHeader..<data.count), keyframe: data[1] & 1 == 1)
            // Acknowledge even a skipped frame, or the PC would stop sending.
            signal?.sendBinary(Data([4]) + data.subdata(in: 4..<8))
        case 2:
            onCursor?(data.subdata(in: 1..<data.count))
        default:
            break
        }
    }

    private func show(_ unit: Data, keyframe: Bool) {
        var picture: [Data] = []
        var sps: Data?
        var pps: Data?
        for nal in H264.units(unit) {
            switch nal[nal.startIndex] & 0x1F {
            case 7: sps = nal
            case 8: pps = nal
            case 9: break
            default: picture.append(nal)
            }
        }
        if let sps, let pps, let next = H264.format(sps: sps, pps: pps) { format = next }
        let renderer = layer.sampleBufferRenderer
        if renderer.status == .failed || renderer.requiresFlushToResumeDecoding {
            renderer.flush()
            if !waitingForKeyframe && !keyframe { askKeyframe() }
            waitingForKeyframe = true
        }
        if waitingForKeyframe && !keyframe {
            // The request or its answer may have been lost: the picture must not stay frozen.
            if asked.duration(to: .now) > .milliseconds(500) { askKeyframe() }
            return
        }
        guard let format, let sample = H264.sample(picture, format: format) else { return }
        waitingForKeyframe = false
        renderer.enqueue(sample)
    }

    private func askKeyframe() {
        asked = .now
        command(["t": "keyframe"])
    }

    func close() {
        onCursor = nil
        onControl = nil
        layer.sampleBufferRenderer.flush(removingDisplayedImage: true, completionHandler: nil)
    }
}

struct CableVideoView: UIViewRepresentable {
    let stream: CableStream

    final class Host: UIView {
        var video: CALayer?
        override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            video?.frame = bounds
            CATransaction.commit()
        }
    }

    func makeUIView(context: Context) -> Host {
        let view = Host()
        view.video = stream.layer
        view.layer.addSublayer(stream.layer)
        return view
    }

    func updateUIView(_ uiView: Host, context: Context) {}
}

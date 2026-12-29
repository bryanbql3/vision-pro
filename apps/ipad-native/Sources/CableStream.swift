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

/// One decoding surface. Everything but its creation happens on its own queue, never on the main thread.
final class VideoScreen: @unchecked Sendable {
    let layer = AVSampleBufferDisplayLayer()
    private let renderer: AVSampleBufferVideoRenderer
    private let queue = DispatchQueue(label: "com.zaalis.visionpro.video", qos: .userInteractive)
    private var format: CMVideoFormatDescription?
    private var waitingForKeyframe = true
    private var asked = ContinuousClock.now
    private var refused = 0

    @MainActor
    init() {
        renderer = layer.sampleBufferRenderer
        layer.videoGravity = .resizeAspect
    }

    /// Shows one access unit. `keyframe` is called when the decoder needs a new starting point,
    /// `done` once this frame has been handed over or skipped.
    func show(_ unit: Data, isKeyframe: Bool, keyframe: @escaping () -> Void, done: @escaping () -> Void) {
        queue.async {
            self.decode(unit, isKeyframe, keyframe)
            done()
        }
    }

    /// Starts again at the next keyframe; the last picture stays on screen.
    func restart() {
        queue.async {
            self.waitingForKeyframe = true
            self.asked = .now
            self.renderer.flush()
        }
    }

    func clear() {
        queue.async { self.renderer.flush(removingDisplayedImage: true, completionHandler: nil) }
    }

    private func decode(_ unit: Data, _ isKeyframe: Bool, _ keyframe: () -> Void) {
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
        // A decoder that keeps refusing frames has to be emptied, or they would pile up behind it.
        refused = renderer.isReadyForMoreMediaData ? 0 : refused + 1
        if renderer.status == .failed || renderer.requiresFlushToResumeDecoding || refused > 30 {
            refused = 0
            renderer.flush()
            if !waitingForKeyframe && !isKeyframe { ask(keyframe) }
            waitingForKeyframe = true
        }
        if waitingForKeyframe && !isKeyframe {
            // The request or its answer may have been lost: the picture must not stay frozen.
            if asked.duration(to: .now) > .milliseconds(500) { ask(keyframe) }
            return
        }
        guard let format, let sample = H264.sample(picture, format: format) else { return }
        waitingForKeyframe = false
        renderer.enqueue(sample)
    }

    private func ask(_ keyframe: () -> Void) {
        asked = .now
        keyframe()
    }
}

/// Frames waiting to be shown, oldest first. Tells when a surface has stopped taking them.
struct FrameBacklog {
    private(set) var waiting: [(id: Data, since: ContinuousClock.Instant)] = []

    mutating func arrived(_ id: Data, at now: ContinuousClock.Instant = .now) { waiting.append((id, now)) }

    /// False when the frame was already given up.
    mutating func shown(_ id: Data) -> Bool {
        guard let index = waiting.firstIndex(where: { $0.id == id }) else { return false }
        waiting.remove(at: index)
        return true
    }

    func stuck(at now: ContinuousClock.Instant = .now, after limit: Duration) -> Bool {
        waiting.first.map { $0.since.duration(to: now) > limit } ?? false
    }

    mutating func giveUp() -> [Data] {
        defer { waiting = [] }
        return waiting.map(\.id)
    }
}

/// Takes the frames from the network thread to the screen and acknowledges them. The surface and the
/// last picture survive a reconnection, and a surface that hangs is replaced by a new one.
final class CablePlayer: @unchecked Sendable {
    static let videoHeader = 8
    private static let hang = Duration.milliseconds(1500)
    private let lock = NSLock()
    private var link: Signaling?
    private var screen: VideoScreen
    private var backlog = FrameBacklog()
    private var cursor: Data?
    private let clock = DispatchSource.makeTimerSource(queue: .global(qos: .userInitiated))
    private var beat: ContinuousClock.Instant?
    private var warned = false
    private var replacing = false
    /// Both are set and called on the main actor.
    @MainActor var onCursor: ((Data) -> Void)?
    @MainActor var onScreen: ((VideoScreen) -> Void)?

    @MainActor
    init() {
        screen = VideoScreen()
        clock.schedule(deadline: .now() + .milliseconds(250), repeating: .milliseconds(250))
        clock.setEventHandler { [weak self] in self?.watch() }
        clock.resume()
    }

    deinit { clock.cancel() }

    var current: VideoScreen { lock.withLock { screen } }

    func bind(_ signal: Signaling) {
        lock.withLock {
            link = signal
            _ = backlog.giveUp()
        }
        signal.onBinary { [weak self, weak signal] data in
            guard let self, let signal else { return }
            self.receive(data, from: signal)
        }
        current.restart()
    }

    /// Writes one line in the PC's log.
    func report(_ text: String) {
        lock.withLock { link }?.enqueue(["t": "cable.control", "m": ["t": "client.log", "text": text] as Message])
    }

    func close() {
        clock.cancel()
        lock.withLock { link = nil }
        current.clear()
    }

    /// One decrypted binary message from the PC, on the network thread.
    private func receive(_ message: Data, from signal: Signaling) {
        let data = Data(message)
        switch data.first {
        case 1 where data.count > Self.videoHeader:
            let id = data.subdata(in: 4..<8)
            let target = lock.withLock { () -> VideoScreen in
                backlog.arrived(id)
                return screen
            }
            target.show(data.subdata(in: Self.videoHeader..<data.count), isKeyframe: data[1] & 1 == 1,
                        keyframe: { [weak self] in self?.askKeyframe() },
                        done: { [weak self, weak signal] in
                // Acknowledge even a skipped frame, or the PC would stop sending.
                guard let self, self.lock.withLock({ self.backlog.shown(id) }) else { return }
                signal?.sendBinary(Data([4]) + id)
            })
        case 2:
            // Only the latest position matters if the interface is late.
            let first = lock.withLock { () -> Bool in
                defer { cursor = data.subdata(in: 1..<data.count) }
                return cursor == nil
            }
            guard first else { return }
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, let latest = self.lock.withLock({ () -> Data? in
                        defer { self.cursor = nil }
                        return self.cursor
                    }) else { return }
                    self.onCursor?(latest)
                }
            }
        default:
            break
        }
    }

    private func askKeyframe() {
        lock.withLock { link }?.enqueue(["t": "cable.control", "m": ["t": "keyframe"] as Message])
    }

    // MARK: Hangs

    /// Four times a second: is the interface answering, and is the decoder taking frames?
    private func watch() {
        let now = ContinuousClock.now
        var line: String?
        let (send, replace) = lock.withLock { () -> (Bool, Bool) in
            var send = false
            if let beat {
                if !warned, beat.duration(to: now) > .seconds(1) {
                    warned = true
                    line = "interface busy for more than 1 s"
                }
            } else {
                beat = now
                send = true
            }
            let replace = !replacing && backlog.stuck(at: now, after: Self.hang)
            if replace { replacing = true }
            return (send, replace)
        }
        if send {
            DispatchQueue.main.async { [weak self] in self?.answered(now) }
        }
        if let line { report(line) }
        if replace {
            report("video surface stuck, replaced")
            DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.replaceScreen() } }
        }
    }

    private func answered(_ sent: ContinuousClock.Instant) {
        let late = sent.duration(to: .now)
        lock.withLock {
            beat = nil
            warned = false
        }
        if late > .milliseconds(400) {
            let ms = late.components.seconds * 1000 + late.components.attoseconds / 1_000_000_000_000_000
            // Off the main thread: it has just been late enough.
            DispatchQueue.global().async { self.report("interface was busy for \(ms) ms") }
        }
    }

    @MainActor
    private func replaceScreen() {
        let fresh = VideoScreen()
        let (signal, lost) = lock.withLock { () -> (Signaling?, [Data]) in
            screen = fresh
            replacing = false
            return (link, backlog.giveUp())
        }
        onScreen?(fresh)
        for id in lost { signal?.sendBinary(Data([4]) + id) }
        askKeyframe()
    }
}

/// Video and input over the cable, as the interface sees them.
@MainActor
final class CableStream: MediaLink {
    private(set) var allowed: Bool
    var onCursor: ((Data) -> Void)? {
        didSet { player.onCursor = onCursor }
    }
    var onControl: ((Message) -> Void)?
    let player = CablePlayer()
    private var signal: Signaling

    init(allowed: Bool, signal: Signaling) {
        self.allowed = allowed
        self.signal = signal
        player.bind(signal)
    }

    /// Goes on over a new connection, with the same surface and the last picture still on it.
    func resume(on signal: Signaling, allowed: Bool) {
        self.allowed = allowed
        self.signal = signal
        player.bind(signal)
    }

    /// Asks the PC to start encoding for this screen.
    func start() throws {
        player.current.restart()
        try signal.offer(StreamOffer.message(type: "cable.offer"))
    }

    func input(_ data: Data, fast: Bool) {
        guard allowed else { return }
        signal.sendBinary(Data([3]) + data)
    }

    func command(_ message: Message) {
        signal.enqueue(["t": "cable.control", "m": message])
    }

    func control(_ message: Message) {
        if message["t"] as? String == "permission" { allowed = message["control"] as? Bool == true }
        onControl?(message)
    }

    func setAllowed(_ value: Bool) { allowed = value }

    func close() {
        onCursor = nil
        onControl = nil
        player.onScreen = nil
        player.close()
    }
}

struct CableVideoView: UIViewRepresentable {
    let stream: CableStream

    final class Host: UIView {
        private var video: CALayer?

        func show(_ next: CALayer) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            next.frame = bounds
            layer.addSublayer(next)
            video?.removeFromSuperlayer()
            video = next
            CATransaction.commit()
        }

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
        view.show(stream.player.current.layer)
        stream.player.onScreen = { [weak view] screen in view?.show(screen.layer) }
        return view
    }

    func updateUIView(_ uiView: Host, context: Context) {}
}

import SwiftUI
import AVFoundation

struct InputSurface: UIViewRepresentable {
    let stream: Stream
    let size: CGSize
    func makeUIView(context: Context) -> Pad { Pad(stream, size) }
    func updateUIView(_ uiView: Pad, context: Context) { uiView.display = size }
    static func dismantleUIView(_ uiView: Pad, coordinator: ()) { uiView.reset() }
}

final class Pad: UIView, UIPointerInteractionDelegate {
    private let stream: Stream
    var display: CGSize
    private var screen: CGRect { AVMakeRect(aspectRatio: display, insideRect: bounds) }
    private var encoder = InputEncoder()
    private var ids = [ObjectIdentifier: UInt8]()
    private var mouse = [ObjectIdentifier: UInt8]()
    private let cursor = UIImageView(image: UIImage(systemName: "arrow.up.left"))

    init(_ stream: Stream, _ size: CGSize) {
        self.stream = stream
        display = size
        super.init(frame: .zero)
        isMultipleTouchEnabled = true
        addInteraction(UIPointerInteraction(delegate: self))
        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(hover)))
        let scroll = UIPanGestureRecognizer(target: self, action: #selector(wheel))
        scroll.allowedScrollTypesMask = .all
        scroll.allowedTouchTypes = []
        addGestureRecognizer(scroll)
        cursor.isHidden = true
        cursor.tintColor = .white
        cursor.frame.size = CGSize(width: 20, height: 20)
        addSubview(cursor)
        stream.onCursor = { [weak self] data in
            guard let self, let update = InputEncoder.cursor(data) else { return }
            self.cursor.isHidden = !update.visible
            self.cursor.frame.origin = CGPoint(x: self.screen.minX + self.screen.width * update.point.x,
                                               y: self.screen.minY + self.screen.height * update.point.y)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(shortcut),
                                               name: .profileShortcut, object: stream)
        NotificationCenter.default.addObserver(self, selector: #selector(reset),
                                               name: UIApplication.willResignActiveNotification, object: nil)
    }

    required init?(coder: NSCoder) { return nil }
    override var canBecomeFirstResponder: Bool { true }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { becomeFirstResponder() }
    }

    @objc private func shortcut() {
        let keys: [UInt16]
        switch UserDefaults.standard.string(forKey: "profile") {
        case "Maya": keys = [70]
        case "Photoshop": keys = [17, 48]
        default: keys = [110]
        }
        stream.input(encoder.combo(keys), fast: false)
    }

    @objc func reset() {
        stream.input(encoder.release(), fast: false)
        ids.removeAll()
        mouse.removeAll()
    }

    private func unit(_ p: CGPoint) -> CGPoint {
        CGPoint(x: (p.x - screen.minX) / max(1, screen.width), y: (p.y - screen.minY) / max(1, screen.height))
    }

    @objc private func hover(_ event: UIHoverGestureRecognizer) {
        let p = event.location(in: self)
        guard screen.contains(p) else { return }
        stream.input(encoder.move(unit(p)), fast: true)
    }

    @objc private func wheel(_ event: UIPanGestureRecognizer) {
        let delta = event.translation(in: self)
        event.setTranslation(.zero, in: self)
        stream.input(encoder.wheel(CGPoint(x: -delta.x * 1.2, y: -delta.y * 1.2),
                                   at: unit(event.location(in: self))), fast: false)
    }

    private func samples(_ touches: Set<UITouch>, _ event: UIEvent?, _ phase: UInt8) {
        var contacts = [Contact]()
        for touch in touches {
            let id = ObjectIdentifier(touch)
            let location = touch.preciseLocation(in: self)
            if phase == 1 && !screen.contains(location) { continue }
            let p = unit(location)
            switch touch.type {
            case .pencil:
                let points = phase == 2 ? event?.coalescedTouches(for: touch) ?? [touch] : [touch]
                for point in points {
                    let vector = point.azimuthUnitVector(in: self)
                    let altitude = point.altitudeAngle
                    func tilt(_ axis: CGFloat) -> CGFloat {
                        atan2(axis * cos(altitude), sin(altitude)) * 180 / .pi
                    }
                    let force = phase >= 3 ? 0 : point.force / max(0.001, point.maximumPossibleForce)
                    let roll: CGFloat
                    if #available(iOS 17.5, *) {
                        roll = point.rollAngle * 180 / .pi
                    } else {
                        roll = 0
                    }
                    let packet = encoder.pen(phase, at: unit(point.preciseLocation(in: self)), pressure: force,
                                             tilt: CGPoint(x: tilt(vector.dx), y: tilt(vector.dy)), twist: roll)
                    stream.input(packet, fast: false)
                }
            case .indirectPointer, .indirect:
                if phase == 1 {
                    let mask = event?.buttonMask.rawValue ?? 1
                    mouse[id] = UInt8(min(4, mask == 0 ? 0 : mask.trailingZeroBitCount))
                }
                guard let button = mouse[id] else { continue }
                if phase == 2 { stream.input(encoder.move(p), fast: true) }
                else { stream.input(encoder.button(button, down: phase == 1, at: p), fast: false) }
                if phase >= 3 { mouse[id] = nil }
            default:
                if phase == 1 { ids[id] = (UInt8(0)..<10).first { !ids.values.contains($0) } }
                guard let slot = ids[id] else { continue }
                let force = touch.maximumPossibleForce > 0 ? touch.force / touch.maximumPossibleForce : 0.5
                contacts.append(Contact(id: slot, phase: phase, point: p, pressure: phase >= 3 ? 0 : force))
                if phase >= 3 { ids[id] = nil }
            }
        }
        if !contacts.isEmpty { stream.input(encoder.touch(contacts), fast: phase == 2) }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) { samples(touches, event, 1) }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) { samples(touches, event, 2) }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { samples(touches, event, 3) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { samples(touches, event, 5) }

    private func keys(_ presses: Set<UIPress>, _ down: Bool) {
        for press in presses {
            guard let key = press.key, let vk = Self.virtualKey(Int(key.keyCode.rawValue)) else { continue }
            stream.input(encoder.key(vk, down: down), fast: false)
        }
    }

    static func virtualKey(_ hid: Int) -> UInt16? {
        switch hid {
        case 4...29: return UInt16(65 + hid - 4)
        case 30...38: return UInt16(49 + hid - 30)
        case 58...69: return UInt16(112 + hid - 58)
        case 89...97: return UInt16(97 + hid - 89)
        case 104...115: return UInt16(124 + hid - 104)
        default:
            let table: [Int: UInt16] = [
                39:48, 40:13, 41:27, 42:8, 43:9, 44:32, 45:189, 46:187, 47:219, 48:221,
                49:220, 51:186, 52:222, 53:192, 54:188, 55:190, 56:191, 57:20,
                70:44, 71:145, 72:19, 73:45, 74:36, 75:33, 76:46, 77:35, 78:34,
                79:39, 80:37, 81:40, 82:38, 83:144, 84:367, 85:106, 86:109, 87:107,
                88:269, 98:96, 99:110, 100:226, 101:93, 224:17, 225:16, 226:18, 227:91,
                228:17, 229:16, 230:18, 231:91
            ]
            return table[hid]
        }
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) { keys(presses, true) }
    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) { keys(presses, false) }
    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) { reset() }
}

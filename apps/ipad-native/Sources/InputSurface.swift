import SwiftUI
import AVFoundation

/// Everything the session sends to the PC, whatever the transport. One encoder, one sequence.
@MainActor
final class InputController: ObservableObject {
    private let media: any MediaLink
    private var encoder = InputEncoder()
    /// Modifier keys latched from the on-screen bar.
    @Published private(set) var held: Set<UInt16> = []
    @Published private(set) var eraser = false
    @Published var keyboard = false

    init(media: any MediaLink) {
        self.media = media
    }

    func send(_ build: (inout InputEncoder) -> Data, fast: Bool = false) {
        media.input(build(&encoder), fast: fast)
    }

    func combo(_ keys: [UInt16]) { send { $0.combo(keys) } }

    func tap(_ key: UInt16) {
        send { $0.key(key, down: true) }
        send { $0.key(key, down: false) }
    }

    func type(_ text: String) {
        if text == "\n" { return tap(13) }
        for packet in encoder.text(text) { media.input(packet, fast: false) }
    }

    func toggle(_ modifier: UInt16) {
        let down = !held.contains(modifier)
        if down { held.insert(modifier) } else { held.remove(modifier) }
        send { $0.key(modifier, down: down) }
    }

    func perform(_ action: PencilAction, at point: CGPoint?) {
        switch action {
        case .eraser: eraser.toggle()
        case .rightClick:
            guard let point else { return }
            send { $0.button(1, down: true, at: point) }
            send { $0.button(1, down: false, at: point) }
        case .undo: combo([17, 90])
        case .redo: combo([17, 89])
        case .none: break
        }
    }

    func frameSelection() {
        switch UserDefaults.standard.string(forKey: "profile") {
        case "Maya": combo([70])
        case "Photoshop": combo([17, 48])
        default: combo([110])
        }
    }

    func release() {
        held.removeAll()
        send { $0.release() }
    }
}

struct InputSurface: UIViewRepresentable {
    let controller: InputController
    let media: any MediaLink
    let size: CGSize
    let keyboard: Bool

    func makeUIView(context: Context) -> Pad { Pad(controller, media, size) }

    func updateUIView(_ uiView: Pad, context: Context) {
        uiView.display = size
        uiView.showKeyboard(keyboard)
    }

    static func dismantleUIView(_ uiView: Pad, coordinator: ()) { uiView.reset() }
}

/// Software keyboard for typing text into the PC.
final class KeyboardCatcher: UIView, UIKeyInput {
    var onText: ((String) -> Void)?
    var onDelete: (() -> Void)?
    override var canBecomeFirstResponder: Bool { true }
    var hasText: Bool { true }
    var autocorrectionType: UITextAutocorrectionType = .no
    var autocapitalizationType: UITextAutocapitalizationType = .none
    var spellCheckingType: UITextSpellCheckingType = .no
    var smartQuotesType: UITextSmartQuotesType = .no
    func insertText(_ text: String) { onText?(text) }
    func deleteBackward() { onDelete?() }
    // Hardware keys arrive as text here; do not forward them a second time as key presses.
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {}
    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {}
    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {}
}

final class Pad: UIView, UIPointerInteractionDelegate, UIPencilInteractionDelegate, UIGestureRecognizerDelegate {
    private let controller: InputController
    private let media: any MediaLink
    var display: CGSize
    private var screen: CGRect { AVMakeRect(aspectRatio: display, insideRect: bounds) }
    private var ids = [ObjectIdentifier: UInt8]()
    private var fingers = [ObjectIdentifier: CGPoint]()
    private var mouse = [ObjectIdentifier: UInt8]()
    private var pencils = Set<ObjectIdentifier>()
    private var lastPencil = Date.distantPast
    private var lastPoint: CGPoint?
    private var hovering = false
    private let cursor = UIImageView(image: UIImage(systemName: "arrow.up.left"))
    private let catcher = KeyboardCatcher()

    init(_ controller: InputController, _ media: any MediaLink, _ size: CGSize) {
        self.controller = controller
        self.media = media
        display = size
        super.init(frame: .zero)
        isMultipleTouchEnabled = true
        addInteraction(UIPointerInteraction(delegate: self))
        let pencil = UIPencilInteraction()
        pencil.delegate = self
        addInteraction(pencil)
        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(hover)))
        let scroll = UIPanGestureRecognizer(target: self, action: #selector(wheel))
        scroll.allowedScrollTypesMask = .all
        scroll.allowedTouchTypes = []
        addGestureRecognizer(scroll)
        cursor.isHidden = true
        cursor.tintColor = .white
        cursor.frame.size = CGSize(width: 20, height: 20)
        addSubview(cursor)
        catcher.onText = { [weak controller] text in MainActor.assumeIsolated { controller?.type(text) } }
        catcher.onDelete = { [weak controller] in MainActor.assumeIsolated { controller?.tap(8) } }
        addSubview(catcher)
        media.onCursor = { [weak self] data in
            guard let self, let update = InputEncoder.cursor(Data(data)) else { return }
            self.cursor.isHidden = !update.visible
            self.cursor.frame.origin = CGPoint(x: self.screen.minX + self.screen.width * update.point.x,
                                               y: self.screen.minY + self.screen.height * update.point.y)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(reset),
                                               name: UIApplication.willResignActiveNotification, object: nil)
    }

    required init?(coder: NSCoder) { return nil }
    override var canBecomeFirstResponder: Bool { true }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { becomeFirstResponder() }
    }

    func showKeyboard(_ visible: Bool) {
        if visible, !catcher.isFirstResponder {
            catcher.becomeFirstResponder()
        } else if !visible, catcher.isFirstResponder {
            catcher.resignFirstResponder()
            becomeFirstResponder()
        }
    }

    @objc func reset() {
        controller.release()
        ids.removeAll()
        fingers.removeAll()
        mouse.removeAll()
        pencils.removeAll()
    }

    private func unit(_ p: CGPoint) -> CGPoint {
        CGPoint(x: max(0, min(1, (p.x - screen.minX) / max(1, screen.width))),
                y: max(0, min(1, (p.y - screen.minY) / max(1, screen.height))))
    }

    private static func tilt(_ vector: CGVector, _ altitude: CGFloat) -> CGPoint {
        func axis(_ value: CGFloat) -> CGFloat { atan2(value * cos(altitude), sin(altitude)) * 180 / .pi }
        return CGPoint(x: axis(vector.dx), y: axis(vector.dy))
    }

    private var buttons: UInt8 { controller.eraser ? 2 : 0 }

    private var rejectsPalm: Bool {
        UserDefaults.standard.object(forKey: "palmRejection") as? Bool ?? true
    }

    private var pencilNearby: Bool {
        !pencils.isEmpty || hovering || Date().timeIntervalSince(lastPencil) < 0.4
    }

    @objc private func hover(_ event: UIHoverGestureRecognizer) {
        let location = event.location(in: self)
        let p = unit(location)
        let over = event.zOffset > 0
        switch event.state {
        case .began, .changed:
            guard screen.contains(location) else { return }
            lastPoint = p
            if over {
                // An Apple Pencil held above the glass.
                hovering = true
                lastPencil = Date()
                PencilMonitor.shared.saw([.used, .hover])
                var roll: CGFloat = 0
                if #available(iOS 17.5, *) {
                    roll = event.rollAngle * 180 / .pi
                    if abs(roll) > 1 { PencilMonitor.shared.saw(.roll) }
                }
                let tilt = Self.tilt(event.azimuthUnitVector(in: self), event.altitudeAngle)
                let flags = buttons
                controller.send({ $0.pen(0, at: p, pressure: 0, tilt: tilt, twist: roll, buttons: flags) }, fast: true)
            } else if pencils.isEmpty {
                controller.send({ $0.move(p) }, fast: true)
            }
        default:
            if hovering {
                hovering = false
                let last = lastPoint ?? p
                let flags = buttons
                controller.send { $0.pen(4, at: last, pressure: 0, tilt: .zero, buttons: flags) }
            }
        }
    }

    @objc private func wheel(_ event: UIPanGestureRecognizer) {
        let delta = event.translation(in: self)
        event.setTranslation(.zero, in: self)
        let at = unit(event.location(in: self))
        controller.send { $0.wheel(CGPoint(x: -delta.x * 1.2, y: -delta.y * 1.2), at: at) }
    }

    // MARK: Apple Pencil double tap and squeeze

    private func action(_ key: String, _ fallback: PencilAction) -> PencilAction {
        PencilAction(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? fallback
    }

    private func doubleTapped() {
        PencilMonitor.shared.saw([.used, .doubleTap])
        controller.perform(action("pencilDoubleTap", .eraser), at: lastPoint)
    }

    func pencilInteractionDidTap(_ interaction: UIPencilInteraction) { doubleTapped() }

    @available(iOS 17.5, *)
    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveTap tap: UIPencilInteraction.Tap) {
        doubleTapped()
    }

    @available(iOS 17.5, *)
    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
        guard squeeze.phase == .ended else { return }
        PencilMonitor.shared.saw([.used, .squeeze])
        controller.perform(action("pencilSqueeze", .rightClick), at: lastPoint)
    }

    // MARK: Contacts

    private func samples(_ touches: Set<UITouch>, _ event: UIEvent?, _ phase: UInt8) {
        var contacts = [Contact]()
        for touch in touches {
            let id = ObjectIdentifier(touch)
            let location = touch.preciseLocation(in: self)
            if phase == 1 && !screen.contains(location) { continue }
            let p = unit(location)
            switch touch.type {
            case .pencil:
                if phase == 1 {
                    cancelFingers()
                    pencils.insert(id)
                }
                guard pencils.contains(id) else { continue }
                lastPencil = Date()
                lastPoint = p
                let points = phase == 2 ? event?.coalescedTouches(for: touch) ?? [touch] : [touch]
                for point in points {
                    var force: CGFloat = 0
                    if phase < 3 {
                        if point.maximumPossibleForce > 0, point.force > 0 {
                            force = point.force / point.maximumPossibleForce
                            PencilMonitor.shared.saw([.used, .pressure])
                        } else {
                            // A Pencil without a pressure sensor still has to draw.
                            force = 0.5
                            PencilMonitor.shared.saw(.used)
                        }
                    }
                    var roll: CGFloat = 0
                    if #available(iOS 17.5, *) {
                        roll = point.rollAngle * 180 / .pi
                        if abs(roll) > 1 { PencilMonitor.shared.saw(.roll) }
                    }
                    let tilt = Self.tilt(point.azimuthUnitVector(in: self), point.altitudeAngle)
                    let at = unit(point.preciseLocation(in: self))
                    let flags = buttons
                    controller.send { $0.pen(phase, at: at, pressure: force, tilt: tilt, twist: roll, buttons: flags) }
                }
                if phase >= 3 { pencils.remove(id) }
            case .indirectPointer, .indirect:
                if phase == 1 {
                    let mask = event?.buttonMask.rawValue ?? 1
                    mouse[id] = UInt8(min(4, mask == 0 ? 0 : mask.trailingZeroBitCount))
                }
                guard let button = mouse[id] else { continue }
                if phase == 2 { controller.send({ $0.move(p) }, fast: true) }
                else { controller.send { $0.button(button, down: phase == 1, at: p) } }
                if phase >= 3 { mouse[id] = nil }
            default:
                if phase == 1 {
                    // The hand resting on the screen while drawing is not a finger gesture.
                    if rejectsPalm && pencilNearby { continue }
                    ids[id] = (UInt8(0)..<10).first { !ids.values.contains($0) }
                }
                guard let slot = ids[id] else { continue }
                let force = touch.maximumPossibleForce > 0 ? touch.force / touch.maximumPossibleForce : 0.5
                contacts.append(Contact(id: slot, phase: phase, point: p, pressure: phase >= 3 ? 0 : force))
                fingers[id] = p
                if phase >= 3 {
                    ids[id] = nil
                    fingers[id] = nil
                }
            }
        }
        if !contacts.isEmpty { controller.send({ $0.touch(contacts) }, fast: phase == 2) }
    }

    /// The Pencil arrived: the fingers already down were the resting hand.
    private func cancelFingers() {
        guard rejectsPalm, !ids.isEmpty else { return }
        let cancelled = ids.map { Contact(id: $0.value, phase: 5, point: fingers[$0.key] ?? .zero, pressure: 0) }
        controller.send { $0.touch(cancelled) }
        ids.removeAll()
        fingers.removeAll()
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) { samples(touches, event, 1) }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) { samples(touches, event, 2) }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { samples(touches, event, 3) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { samples(touches, event, 5) }

    // MARK: Hardware keyboard

    private func keys(_ presses: Set<UIPress>, _ down: Bool) {
        for press in presses {
            guard let key = press.key, let vk = Self.virtualKey(Int(key.keyCode.rawValue)) else { continue }
            controller.send { $0.key(vk, down: down) }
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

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
    @Published var wheel: WheelState?
    @Published private(set) var detected: CreativeApp?
    @Published private(set) var reported: AppContext?
    @Published private(set) var brushes: [String] = []
    /// Size of the drawing surface, to keep the wheel on screen.
    var area = CGSize(width: 1024, height: 768)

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

    // MARK: Wheel and application presets

    /// Forced application from the settings, or "auto" to follow the PC.
    private var choice: String { UserDefaults.standard.string(forKey: "appProfile") ?? "auto" }
    private var dwell: Task<Void, Never>?
    /// A sub-menu opened, at this place on the surface.
    var onSection: ((CGPoint) -> Void)?
    private var hovered = WheelTarget.outside
    /// Where the Pencil rested when the section changed: it must move away before it counts again.
    private var blocked: WheelTarget?

    var app: CreativeApp { CreativeApp.current(choice: choice, detected: detected) }

    /// The Blender add-on's report, only while the ring is shaped for Blender.
    var context: AppContext? { app == .blender ? reported : nil }

    var menu: WheelMenu? { WheelCatalog.menu(app: app, context: context, brushes: brushes) }

    var page: WheelPage? {
        guard let id = wheel?.path.last, let page = menu?.pages[id] else { return nil }
        return WheelStore.applied(to: page, linked: app != .blender || context != nil)
    }

    func follow(_ detected: CreativeApp?, _ context: AppContext?) {
        let previous = (app: app, mode: self.context?.mode)
        self.detected = detected
        reported = context
        if let context, context.mode.hasPrefix("PAINT") || context.mode == "SCULPT" {
            let key = "brushSlots.\(context.mode)"
            let seed = context.mode == "SCULPT" ? WheelCatalog.sculptBrushes : []
            let stored = UserDefaults.standard.stringArray(forKey: key) ?? seed
            brushes = BrushSlots.merge(stored, recent: context.recent)
            UserDefaults.standard.set(brushes, forKey: key)
        }
        // Leaving the application closes its ring.
        if app != previous.app {
            closeWheel()
        } else if self.context?.mode != previous.mode, let menu {
            wheel?.align(with: menu)
        }
    }

    /// Does nothing outside a supported application.
    func openWheel(at point: CGPoint?) {
        guard let menu else { return }
        let center = point ?? CGPoint(x: area.width / 2, y: area.height / 2)
        release()
        hovered = .hub
        blocked = .hub
        wheel = WheelState(center: WheelGeometry.clamp(center, in: area), path: menu.start)
    }

    func closeWheel() {
        disarm()
        wheel = nil
    }

    /// Redraws after a shortcut was edited.
    func refresh() { objectWillChange.send() }

    func target(at point: CGPoint) -> WheelTarget {
        guard let wheel, let page else { return .outside }
        return WheelGeometry.target(at: point, center: wheel.center, count: page.items.count)
    }

    /// Forgets where the pointer was: pointing again starts the hold over.
    func disarm() {
        dwell?.cancel()
        hovered = .outside
    }

    /// The Pencil moves over the ring: holding on a section opens it, on the centre goes back.
    func point(at point: CGPoint) {
        guard let center = wheel?.center, let page else { return }
        wheel?.pointer = point
        if case .seat(let index) = target(at: point) { wheel?.highlight = index } else { wheel?.highlight = nil }
        let resting = WheelGeometry.resting(at: point, center: center, count: page.items.count)
        guard resting != hovered else { return }
        dwell?.cancel()
        hovered = resting
        guard resting != blocked else { return }
        blocked = nil
        guard let seconds = WheelOpening.delay(), opens(resting) else { return }
        dwell = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { self?.rest(on: resting) }
        }
    }

    /// Whether holding on this target leads somewhere.
    private func opens(_ target: WheelTarget) -> Bool {
        switch target {
        case .hub: return (wheel?.path.count ?? 0) > 1
        case .seat(let index):
            guard let page, page.items.indices.contains(index) else { return false }
            return page.items[index].opens != nil
        case .outside: return false
        }
    }

    private func rest(on target: WheelTarget) {
        switch target {
        case .hub: back()
        case .seat(let index):
            if let page, page.items.indices.contains(index), page.items[index].opens != nil {
                choose(page.items[index])
            }
        case .outside: break
        }
    }

    /// A finger or Pencil tip lifted from the screen.
    func lift(at point: CGPoint) {
        dwell?.cancel()
        switch target(at: point) {
        case .hub: hubTapped()
        case .seat(let index): choose(seat: index)
        case .outside: closeWheel()
        }
    }

    func hubTapped() {
        if (wheel?.path.count ?? 0) > 1 { back() } else { closeWheel() }
    }

    func back() {
        guard let menu, let action = wheel?.back(in: menu) else { return }
        blocked = hovered
        run(action)
    }

    func choose(seat index: Int) {
        guard let page, page.items.indices.contains(index) else { return }
        choose(page.items[index])
    }

    func choose(_ item: WheelItem) {
        dwell?.cancel()
        if let section = item.opens {
            wheel?.enter(section)
            if let wheel { onSection?(wheel.pointer ?? wheel.center) }
            blocked = hovered
        } else {
            closeWheel()
        }
        run(item.action)
    }

    private func run(_ action: WheelAction) {
        switch action {
        case .keys(let steps):
            Task {
                for (index, step) in steps.enumerated() {
                    // Menus typed letter by letter need a moment to open.
                    if index > 0 { try? await Task.sleep(for: .milliseconds(60)) }
                    combo(step)
                }
            }
        case .command(let command, let value):
            media.command(["t": "app.command", "command": command, "value": value])
        case .undo: combo(app.undoKeys)
        case .redo: combo(app.redoKeys)
        case .eraser: eraser.toggle()
        case .nothing: break
        }
    }

    func perform(_ action: PencilAction, at point: CGPoint?) {
        switch action {
        case .wheel: break // The surface opens it where the Pencil is.
        case .eraser: eraser.toggle()
        case .rightClick:
            guard let point else { return }
            send { $0.button(1, down: true, at: point) }
            send { $0.button(1, down: false, at: point) }
        case .undo: combo(app.undoKeys)
        case .redo: combo(app.redoKeys)
        case .none: break
        }
    }

    func frameSelection() { combo(app.frameKeys) }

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
    private var hoverPoint: CGPoint?
    private var squeezeOpened = false
    /// Fingers driving the 3D view, and the buttons and keys that gesture holds on the PC.
    private var gestures = FingerGestures()
    private var gestureIDs = [ObjectIdentifier: Int]()
    private var gestureApp = CreativeApp.other
    private var gestureKeys: [UInt16] = []
    private var moved = [Int: CGPoint]()
    // Three-finger swipes belong to the view, not to the system's undo.
    override var editingInteractionConfiguration: UIEditingInteractionConfiguration { .none }
    private let cursor = UIImageView(image: UIImage(systemName: "arrow.up.left"))
    private let catcher = KeyboardCatcher()
    private var canvasFeedback: UIFeedbackGenerator?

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
        controller.onSection = { [weak self] point in self?.tick(at: point) }
        media.onCursor = { [weak self] data in
            guard let self, let update = InputEncoder.cursor(Data(data)) else { return }
            self.cursor.isHidden = !update.visible
            self.cursor.frame.origin = CGPoint(x: self.screen.minX + self.screen.width * update.point.x,
                                               y: self.screen.minY + self.screen.height * update.point.y)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(reset),
                                               name: UIApplication.willResignActiveNotification, object: nil)
    }

    /// One very light tick. An iPad has no vibration of its own: Apple Pencil Pro plays it.
    private func tick(at point: CGPoint) {
        if UIDevice.current.userInterfaceIdiom == .phone {
            UISelectionFeedbackGenerator().selectionChanged()
        } else if #available(iOS 17.5, *) {
            let generator = canvasFeedback as? UICanvasFeedbackGenerator ?? UICanvasFeedbackGenerator(view: self)
            canvasFeedback = generator
            generator.alignmentOccurred(at: point)
        }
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
        cancelGestures()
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

    override func layoutSubviews() {
        super.layoutSubviews()
        controller.area = bounds.size
    }

    @objc private func hover(_ event: UIHoverGestureRecognizer) {
        let location = event.location(in: self)
        hoverPoint = event.state == .began || event.state == .changed ? location : nil
        // The wheel is up: the PC cursor stays where the shortcut must apply.
        if controller.wheel != nil {
            hovering = false
            return
        }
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
        run(action("pencilDoubleTap", .eraser))
    }

    private func run(_ chosen: PencilAction) {
        if chosen == .wheel {
            if controller.wheel == nil { controller.openWheel(at: hoverPoint) } else { controller.closeWheel() }
        } else {
            controller.perform(chosen, at: lastPoint)
        }
    }

    func pencilInteractionDidTap(_ interaction: UIPencilInteraction) { doubleTapped() }

    @available(iOS 17.5, *)
    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveTap tap: UIPencilInteraction.Tap) {
        doubleTapped()
    }

    @available(iOS 17.5, *)
    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
        let chosen = action("pencilSqueeze", .wheel)
        let location = squeeze.hoverPose?.location ?? hoverPoint
        if squeeze.phase == .ended { PencilMonitor.shared.saw([.used, .squeeze]) }
        guard chosen == .wheel else {
            if squeeze.phase == .ended { controller.perform(chosen, at: lastPoint) }
            return
        }
        // Squeeze, point at a tool, let go. A short squeeze leaves the wheel open.
        switch squeeze.phase {
        case .began:
            squeezeOpened = controller.wheel == nil
            if squeezeOpened { controller.openWheel(at: location) }
        case .changed:
            if let location { controller.point(at: location) }
        case .ended:
            if let location, case .seat(let index) = controller.target(at: location) {
                controller.choose(seat: index)
            } else if !squeezeOpened {
                controller.closeWheel()
            }
        default:
            controller.closeWheel()
        }
    }

    // MARK: Contacts

    /// Fingers navigate in Blender and Maya; elsewhere they are real touches on the PC.
    private func navigate(_ touch: UITouch, _ phase: UInt8) -> Bool {
        let id = ObjectIdentifier(touch)
        let location = touch.preciseLocation(in: self)
        if phase == 1 {
            if gestureIDs.isEmpty { gestureApp = controller.app }
            guard gestureApp == .blender || gestureApp == .maya else { return false }
            if rejectsPalm && pencilNearby { return true }
            let slot = (0..<10).first { !gestureIDs.values.contains($0) } ?? 0
            gestureIDs[id] = slot
            gestures.begin(slot, at: location)
            return true
        }
        guard let slot = gestureIDs[id] else { return gestureApp == .blender || gestureApp == .maya }
        if phase == 2 {
            moved[slot] = location
        } else {
            emit(gestures.end(slot, cancelled: phase == 5))
            gestureIDs[id] = nil
        }
        return true
    }

    private func cancelGestures() {
        emit(gestures.cancel())
        gestureIDs.removeAll()
    }

    private func emit(_ commands: [FingerGestures.Command]) {
        // A finger must not paint or sculpt by accident.
        let brushing = controller.context.map { $0.mode == "SCULPT" || $0.mode.hasPrefix("PAINT") } ?? false
        for command in commands {
            switch command {
            case .click(let point):
                if brushing { continue }
                let at = unit(point)
                controller.send { $0.button(0, down: true, at: at) }
                controller.send { $0.button(0, down: false, at: at) }
            case .begin(let kind, let point):
                if brushing && kind == .select { continue }
                let binding = FingerGestures.binding(kind, app: gestureApp)
                gestureKeys = binding.keys.filter { !controller.held.contains($0) }
                for key in gestureKeys { controller.send { $0.key(key, down: true) } }
                let at = unit(point)
                controller.send { $0.button(binding.button, down: true, at: at) }
            case .move(let point):
                let at = unit(point)
                controller.send({ $0.move(at) }, fast: true)
            case .end(let kind, let point):
                if brushing && kind == .select { continue }
                let button = FingerGestures.binding(kind, app: gestureApp).button
                let at = unit(point)
                controller.send { $0.button(button, down: false, at: at) }
                for key in gestureKeys { controller.send { $0.key(key, down: false) } }
                gestureKeys = []
            case .zoom(let steps, let point):
                let at = unit(point)
                // Fingers apart come closer: that is the wheel turned away from the user.
                controller.send { $0.wheel(CGPoint(x: 0, y: CGFloat(-steps) * 120), at: at) }
            }
        }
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
                if phase == 1 {
                    cancelFingers()
                    if rejectsPalm { cancelGestures() }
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
                if ids[id] == nil, navigate(touch, phase) { continue }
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
        if !moved.isEmpty {
            emit(gestures.move(moved))
            moved.removeAll()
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

import SwiftUI

/// The application the wheel and the toolbar are shaped for.
enum CreativeApp: String, CaseIterable, Identifiable {
    case blender, houdini, maya, zbrush, photoshop, other

    var id: String { rawValue }
    var title: String {
        switch self {
        case .blender: return "Blender"
        case .houdini: return "Houdini"
        case .maya: return "Maya"
        case .zbrush: return "ZBrush"
        case .photoshop: return "Photoshop"
        case .other: return localized("Bureau", "Desktop")
        }
    }

    /// The application's own colour, behind the white icons of the ring.
    var tint: Color {
        switch self {
        case .blender: return Color(red: 0.91, green: 0.49, blue: 0.05)
        case .houdini: return .orange
        case .maya: return Color(red: 0.05, green: 0.55, blue: 0.64)
        case .zbrush: return Color(red: 0.50, green: 0.29, blue: 0.16)
        case .photoshop: return Color(red: 0.11, green: 0.42, blue: 0.78)
        case .other: return Color(white: 0.3)
        }
    }

    /// `choice` is the setting ("auto" or a forced application), `detected` what the PC reports.
    static func current(choice: String, detected: CreativeApp?) -> CreativeApp {
        CreativeApp(rawValue: choice) ?? detected ?? .other
    }

    var frameKeys: [UInt16] {
        switch self {
        case .houdini, .maya, .zbrush: return [70]
        case .photoshop: return [17, 48]
        case .blender, .other: return [110]
        }
    }

    var undoKeys: [UInt16] { [17, 90] }
    var redoKeys: [UInt16] {
        switch self {
        case .blender, .zbrush, .photoshop: return [17, 16, 90]
        case .houdini, .maya, .other: return [17, 89]
        }
    }
}

/// What the Blender add-on reports.
struct AppContext: Equatable {
    var mode = ""
    var brush = ""
    var recent: [String] = []

    init(mode: String = "", brush: String = "", recent: [String] = []) {
        self.mode = mode
        self.brush = brush
        self.recent = recent
    }

    init?(message: [String: Any]) {
        guard let mode = message["mode"] as? String, !mode.isEmpty else { return nil }
        self.init(mode: mode, brush: message["brush"] as? String ?? "",
                  recent: message["recent"] as? [String] ?? [])
    }
}

enum WheelAction: Codable, Equatable {
    /// Key combinations pressed one after the other (ZBrush menus are typed letter by letter).
    case keys([[UInt16]])
    /// Handled by the add-on inside the application.
    case command(String, String)
    case undo, redo, eraser, nothing
}

struct WheelItem: Codable, Equatable {
    var label: String
    var symbol: String
    var action: WheelAction
    /// Section this seat leads to; `action` then runs on the way in.
    var opens: String? = nil

    static func key(_ label: String, _ symbol: String, _ keys: [UInt16]) -> WheelItem {
        WheelItem(label: label, symbol: symbol, action: .keys([keys]))
    }

    static func typed(_ label: String, _ symbol: String, _ letters: String) -> WheelItem {
        WheelItem(label: label, symbol: symbol, action: .keys(letters.utf8.map { [UInt16($0)] }))
    }

    static func menu(_ label: String, _ symbol: String, _ page: String,
                     _ action: WheelAction = .nothing) -> WheelItem {
        WheelItem(label: label, symbol: symbol, action: action, opens: page)
    }

    static func command(_ label: String, _ symbol: String, _ command: String, _ value: String) -> WheelItem {
        WheelItem(label: label, symbol: symbol, action: .command(command, value))
    }

    static func brush(_ name: String) -> WheelItem {
        let symbol: String
        switch name {
        case "Smooth": symbol = "drop"
        case "Grab", "Snake Hook": symbol = "hand.raised"
        case "Mask": symbol = "theatermasks"
        default: symbol = "paintbrush.pointed"
        }
        return command(name, symbol, "brush", name)
    }
}

struct WheelPage: Equatable {
    let id: String
    let title: String
    let items: [WheelItem]
    /// Runs when going back from this section, e.g. leaving Edit mode.
    var leave: WheelAction = .nothing
}

/// The sections of one application, and where the ring opens in the current context.
struct WheelMenu: Equatable {
    let pages: [String: WheelPage]
    let start: [String]
    /// Sections in the order they are listed in the settings.
    let order: [String]

    init(_ pages: [WheelPage], start: [String]) {
        order = pages.map(\.id)
        self.pages = Dictionary(uniqueKeysWithValues: pages.map { ($0.id, $0) })
        self.start = start
    }
}

/// Recently used brushes keep their place on the wheel: a new one takes the seat of the least
/// recently used, so the hand can rely on positions.
enum BrushSlots {
    static func merge(_ slots: [String], recent: [String], count: Int = 8) -> [String] {
        var result = Array(slots.prefix(count))
        for name in recent.prefix(count) where !result.contains(name) {
            if result.count < count {
                result.append(name)
                continue
            }
            func age(_ brush: String) -> Int { recent.firstIndex(of: brush) ?? Int.max }
            let ages = result.map(age)
            if let oldest = ages.indices.max(by: { ages[$0] < ages[$1] }) { result[oldest] = name }
        }
        return result
    }
}

/// Roots share the same seats everywhere, so the hand learns them once: sections at the top,
/// move on the right, rotate at the bottom, scale on the left, delete between the last two.
enum WheelCatalog {
    static let sculptBrushes = ["Draw", "Clay Strips", "Smooth", "Grab", "Inflate/Deflate",
                                "Crease Polish", "Flatten/Contrast", "Mask"]

    /// No ring outside the supported applications.
    static func menu(app: CreativeApp, context: AppContext?, brushes: [String]) -> WheelMenu? {
        switch app {
        case .blender: return blender(context, brushes)
        case .houdini:
            let scene = WheelPage(id: "houdini.scene", title: "Scène", items: [
                .key("Sélection", "cursorarrow", [83]),
                .key("Déplacer", "move.3d", [84]),
                .key("Tourner", "rotate.right", [82]),
                .key("Échelle", "arrow.up.left.and.arrow.down.right", [69]),
                .key("Cadrer", "viewfinder", [70]),
                .key("Menu", "list.bullet", [9]),
                .key("Supprimer", "trash", [46]),
                .key("Accueil", "house", [72])
            ])
            return WheelMenu([scene], start: [scene.id])
        case .maya: return maya
        case .zbrush: return zbrush
        case .photoshop: return photoshop
        case .other: return nil
        }
    }

    private static func transform(move: [UInt16], rotate: [UInt16], scale: [UInt16]) -> [WheelItem] {
        [.key(localized("Déplacer", "Move"), "arrow.up.and.down.and.arrow.left.and.right", move),
         .key(localized("Tourner", "Rotate"), "arrow.triangle.2.circlepath", rotate),
         .key(localized("Échelle", "Scale"), "arrow.up.left.and.arrow.down.right", scale)]
    }

    private static func delete(_ keys: [UInt16]) -> WheelItem {
        .key(localized("Supprimer", "Delete"), "trash", keys)
    }

    // MARK: Blender

    private static func blender(_ context: AppContext?, _ brushes: [String]) -> WheelMenu {
        // With the add-on the PC switches mode by itself; without it the keys do the same job.
        let linked = context != nil
        func mode(_ value: String) -> WheelAction {
            linked ? .command("mode", value) : .keys([[9]])
        }
        func select(_ label: String, _ symbol: String, _ value: String, _ key: UInt16) -> WheelItem {
            linked ? .command(label, symbol, "select", value) : .key(label, symbol, [key])
        }
        let t = transform(move: [71], rotate: [82], scale: [83])
        let frame = WheelItem.key(localized("Cadrer", "Frame"), "viewfinder", [110])

        let object = WheelPage(id: "blender.object", title: localized("Objet", "Object"), items: [
            .menu(localized("Édition", "Edit"), "point.3.connected.trianglepath.dotted", "blender.edit", mode("EDIT")),
            linked ? .menu("Sculpt", "hand.draw", "blender.sculpt", mode("SCULPT"))
                   : .menu(localized("Vue", "View"), "eye", "blender.view"),
            t[0],
            linked ? .menu(localized("Ajouter", "Add"), "plus", "blender.add")
                   : .key(localized("Ajouter", "Add"), "plus", [16, 65]),
            t[1], delete([88]), t[2],
            .menu(localized("Objet", "Object"), "cube", "blender.tools")
        ])
        let edit = WheelPage(id: "blender.edit", title: localized("Édition", "Edit"), items: [
            select("Edge", "line.diagonal", "EDGE", 50),
            select("Face", "square.fill", "FACE", 51),
            t[0],
            .menu(localized("Modéliser", "Model"), "hammer", "blender.model"),
            t[1], delete([88]), t[2],
            select("Vertex", "smallcircle.filled.circle", "VERT", 49)
        ], leave: mode("OBJECT"))
        let model = WheelPage(id: "blender.model", title: localized("Modéliser", "Model"), items: [
            .key("Extrude", "arrow.up.square", [69]),
            .key("Inset", "square.inset.filled", [73]),
            .key("Bevel", "app", [17, 66]),
            .key("Loop cut", "square.split.1x2", [17, 82]),
            .key("Knife", "scissors", [75]),
            .key("Merge", "arrow.triangle.merge", [77]),
            .key("Fill", "square.dashed", [70]),
            .key(localized("Tout", "All"), "square.grid.3x3", [65])
        ])
        let tools = WheelPage(id: "blender.tools", title: localized("Objet", "Object"), items: [
            .key(localized("Dupliquer", "Duplicate"), "plus.square.on.square", [16, 68]),
            frame,
            .key(localized("Joindre", "Join"), "link", [17, 74]),
            .key(localized("Appliquer", "Apply"), "checkmark", [17, 65]),
            .key(localized("Masquer", "Hide"), "eye.slash", [72]),
            .key(localized("Afficher", "Show"), "eye", [18, 72])
        ])
        let view = WheelPage(id: "blender.view", title: localized("Vue", "View"), items: [
            frame,
            .key(localized("Face", "Front"), "square", [97]),
            .key(localized("Droite", "Right"), "square.righthalf.filled", [99]),
            .key(localized("Dessus", "Top"), "square.tophalf.filled", [103]),
            .key(localized("Caméra", "Camera"), "camera", [96]),
            .key("Persp", "cube.transparent", [101])
        ])
        func add(_ label: String, _ symbol: String, _ value: String) -> WheelItem {
            .command(label, symbol, "add", value)
        }
        let primitives = WheelPage(id: "blender.add", title: localized("Ajouter", "Add"), items: [
            add("Cube", "cube", "CUBE"),
            add(localized("Sphère", "Sphere"), "globe", "UV_SPHERE"),
            add("Ico", "hexagon", "ICO_SPHERE"),
            add(localized("Cylindre", "Cylinder"), "cylinder", "CYLINDER"),
            add(localized("Plan", "Plane"), "square", "PLANE"),
            add(localized("Cône", "Cone"), "cone", "CONE"),
            add("Torus", "torus", "TORUS"),
            add(localized("Vide", "Empty"), "move.3d", "EMPTY")
        ])

        let current = context?.mode ?? "OBJECT"
        let painting = current == "SCULPT" || current.hasPrefix("PAINT")
        // Brush names belong to the mode they were used in.
        let sculpting = current == "SCULPT" && !brushes.isEmpty ? brushes : sculptBrushes
        let sculpt = WheelPage(id: "blender.sculpt", title: "Sculpt",
                               items: sculpting.map(WheelItem.brush), leave: mode("OBJECT"))
        let paint = WheelPage(id: "blender.paint", title: localized("Brosses", "Brushes"),
                              items: (painting && current != "SCULPT" ? brushes : []).map(WheelItem.brush),
                              leave: mode("OBJECT"))
        var path = ["blender.object"]
        if current == "EDIT_MESH" { path.append("blender.edit") }
        if current == "SCULPT" { path.append("blender.sculpt") }
        if current.hasPrefix("PAINT"), !paint.items.isEmpty { path.append("blender.paint") }
        return WheelMenu([object, edit, model, tools, view, primitives, sculpt, paint], start: path)
    }

    // MARK: Maya

    private static var maya: WheelMenu {
        let t = transform(move: [87], rotate: [69], scale: [82])
        let components = WheelItem.menu(localized("Composants", "Components"), "point.3.connected.trianglepath.dotted",
                                        "maya.components", .keys([[120]]))
        let object = WheelPage(id: "maya.object", title: localized("Objet", "Object"), items: [
            components,
            .menu(localized("Affichage", "Display"), "eye", "maya.display"),
            t[0],
            .menu(localized("Objet", "Object"), "cube", "maya.tools"),
            t[1], delete([46]), t[2],
            .key(localized("Sélection", "Select"), "cursorarrow", [81])
        ])
        let parts = WheelPage(id: "maya.components", title: localized("Composants", "Components"), items: [
            .key("Edge", "line.diagonal", [121]),
            .key("Face", "square.fill", [122]),
            t[0],
            .menu(localized("Modéliser", "Model"), "hammer", "maya.model"),
            t[1], delete([46]), t[2],
            .key("Vertex", "smallcircle.filled.circle", [120])
        ], leave: .keys([[119]]))
        let model = WheelPage(id: "maya.model", title: localized("Modéliser", "Model"), items: [
            .key("Extrude", "arrow.up.square", [17, 69]),
            .key("Bevel", "app", [17, 66]),
            .key(localized("Répéter", "Repeat"), "repeat", [71]),
            .key("Multi", "square.grid.3x3", [118])
        ])
        let tools = WheelPage(id: "maya.tools", title: localized("Objet", "Object"), items: [
            .key(localized("Dupliquer", "Duplicate"), "plus.square.on.square", [17, 68]),
            .key(localized("Grouper", "Group"), "square.stack", [17, 71]),
            .key(localized("Parenter", "Parent"), "link", [80]),
            .key(localized("Détacher", "Unparent"), "scissors", [16, 80]),
            .key(localized("Répéter", "Repeat"), "repeat", [71]),
            .key(localized("Masquer", "Hide"), "eye.slash", [17, 72])
        ])
        let display = WheelPage(id: "maya.display", title: localized("Affichage", "Display"), items: [
            .key(localized("Cadrer", "Frame"), "viewfinder", [70]),
            .key(localized("Filaire", "Wireframe"), "cube.transparent", [52]),
            .key(localized("Ombré", "Shaded"), "cube.fill", [53]),
            .key("Textures", "checkerboard.rectangle", [54]),
            .key(localized("Lumières", "Lights"), "lightbulb", [55]),
            .key("Smooth", "circle", [51]),
            .key("Cage", "square.grid.3x3", [49]),
            .key(localized("Tout", "All"), "arrow.up.left.and.down.right.magnifyingglass", [65])
        ])
        return WheelMenu([object, parts, model, tools, display], start: ["maya.object"])
    }

    // MARK: ZBrush

    private static var zbrush: WheelMenu {
        let t = transform(move: [87], rotate: [82], scale: [69])
        let root = WheelPage(id: "zbrush.root", title: "ZBrush", items: [
            .menu(localized("Brosses", "Brushes"), "paintbrush.pointed", "zbrush.brushes"),
            .menu(localized("Géométrie", "Geometry"), "square.3.layers.3d", "zbrush.geometry"),
            t[0],
            .menu(localized("Masque", "Mask"), "theatermasks", "zbrush.mask"),
            t[1],
            .key(localized("Symétrie", "Symmetry"), "arrow.left.and.right.righttriangle.left.righttriangle.right", [88]),
            t[2],
            .menu(localized("Vue", "View"), "eye", "zbrush.view")
        ])
        let brushes = WheelPage(id: "zbrush.brushes", title: localized("Brosses", "Brushes"), items: [
            .typed("Standard", "paintbrush.pointed", "BST"), .typed("ClayBuildup", "square.3.layers.3d", "BCB"),
            .typed("Move", "hand.raised", "BMV"), .typed("DamStandard", "scribble", "BDS"),
            .typed("hPolish", "wand.and.stars", "BHP"), .typed("TrimDynamic", "scissors", "BTD"),
            .typed("Inflate", "circle.fill", "BIN"), .typed("SnakeHook", "hand.draw", "BSH")
        ])
        let geometry = WheelPage(id: "zbrush.geometry", title: localized("Géométrie", "Geometry"), items: [
            .key(localized("Diviser", "Divide"), "square.grid.3x3", [17, 68]),
            .key(localized("Niveau +", "Level +"), "plus", [68]),
            .key(localized("Niveau −", "Level −"), "minus", [16, 68]),
            .key("Draw", "pencil.tip", [81])
        ])
        let mask = WheelPage(id: "zbrush.mask", title: localized("Masque", "Mask"), items: [
            .key(localized("Effacer", "Clear"), "xmark", [17, 16, 65]),
            .key(localized("Inverser", "Invert"), "circle.lefthalf.filled", [17, 73])
        ])
        let view = WheelPage(id: "zbrush.view", title: localized("Vue", "View"), items: [
            .key(localized("Cadrer", "Frame"), "viewfinder", [70]),
            .key("PolyFrame", "square.grid.3x3", [16, 70]),
            .key("Persp", "cube.transparent", [80]),
            .key("Solo", "circle.dashed", [17, 16, 83]),
            .key(localized("Sol", "Floor"), "square.bottomhalf.filled", [16, 80])
        ])
        return WheelMenu([root, brushes, geometry, mask, view], start: ["zbrush.root"])
    }

    // MARK: Photoshop

    private static var photoshop: WheelMenu {
        let root = WheelPage(id: "photoshop.root", title: "Photoshop", items: [
            .key(localized("Pinceau", "Brush"), "paintbrush.pointed", [66]),
            .key(localized("Gomme", "Eraser"), "eraser", [69]),
            .key(localized("Déplacer", "Move"), "arrow.up.and.down.and.arrow.left.and.right", [86]),
            .menu(localized("Sélection", "Select"), "lasso", "photoshop.select"),
            .key(localized("Transformer", "Transform"), "crop.rotate", [17, 84]),
            delete([46]),
            .key(localized("Pipette", "Eyedropper"), "eyedropper", [73]),
            .key(localized("Ajuster", "Fit"), "viewfinder", [17, 48])
        ])
        let select = WheelPage(id: "photoshop.select", title: localized("Sélection", "Select"), items: [
            .key("Lasso", "lasso", [76]),
            .key("Rectangle", "rectangle.dashed", [77]),
            .key(localized("Tout", "All"), "square.dashed", [17, 65]),
            .key(localized("Désélect.", "Deselect"), "xmark", [17, 68]),
            .key(localized("Inverser", "Invert"), "circle.lefthalf.filled", [17, 16, 73])
        ])
        return WheelMenu([root, select], start: ["photoshop.root"])
    }
}

/// One seat changed by the user.
struct Shortcut: Codable, Equatable {
    var label: String
    var keys: [UInt16]
}

/// The user's changes to the ring, shared with the PC: the newest edit wins.
struct RingDocument: Codable, Equatable {
    var updated: Int64 = 0
    var items: [String: Shortcut] = [:]

    var message: [String: Any] {
        ["t": "ring.save", "updated": updated,
         "items": items.mapValues { ["label": $0.label, "keys": $0.keys.map(Int.init)] as [String: Any] }]
    }

    init(updated: Int64 = 0, items: [String: Shortcut] = [:]) {
        self.updated = updated
        self.items = items
    }

    init?(message: [String: Any]) {
        var fields = message
        fields["t"] = nil
        guard JSONSerialization.isValidJSONObject(fields),
              let data = try? JSONSerialization.data(withJSONObject: fields),
              let document = try? JSONDecoder().decode(RingDocument.self, from: data) else { return nil }
        guard (0...9_000_000_000_000).contains(document.updated), document.items.count <= 128,
              document.items.allSatisfy({ id, item in
                  (1...40).contains(id.utf8.count) && (1...24).contains(item.label.count)
                  && !item.label.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
                  && (1...4).contains(item.keys.count) && item.keys.allSatisfy { (8...254).contains($0) }
              }) else { return nil }
        self = document
    }
}

enum WheelStore {
    private static var key: String {
        UserDefaults.standard.string(forKey: "selectedRing") ?? "ringDocument"
    }

    static func selectPC(_ fingerprint: String) {
        let defaults = UserDefaults.standard
        let destination = "ringDocument." + fingerprint
        if defaults.string(forKey: "selectedRing") == nil, defaults.data(forKey: destination) == nil {
            defaults.set(defaults.data(forKey: "ringDocument"), forKey: destination)
        }
        defaults.set(destination, forKey: "selectedRing")
    }
    static let changed = Notification.Name("ringChanged")

    static func document() -> RingDocument {
        guard let data = UserDefaults.standard.data(forKey: key) else { return RingDocument() }
        return (try? JSONDecoder().decode(RingDocument.self, from: data)) ?? RingDocument()
    }

    static func store(_ document: RingDocument) {
        UserDefaults.standard.set(try? JSONEncoder().encode(document), forKey: key)
    }

    static func save(_ item: WheelItem?, page: String, seat: Int) {
        var document = document()
        if let item, case .keys(let steps) = item.action, let keys = steps.first {
            document.items["\(page).\(seat)"] = Shortcut(label: String(item.label.prefix(24)), keys: keys)
        } else {
            document.items["\(page).\(seat)"] = nil
        }
        commit(document)
    }

    static func reset() {
        var document = document()
        document.items = [:]
        commit(document)
    }

    private static func commit(_ edited: RingDocument) {
        var document = edited
        document.updated = max(Int64(Date().timeIntervalSince1970 * 1000), document.updated + 1)
        store(document)
        NotificationCenter.default.post(name: changed, object: nil)
    }

    /// Takes the PC's copy when it is newer. Returns the local one when the PC must take it instead.
    static func merge(_ remote: RingDocument) -> RingDocument? {
        let local = document()
        if remote.updated > local.updated { store(remote) }
        return local.updated > remote.updated ? local : nil
    }

    static func applied(to page: WheelPage) -> WheelPage {
        let custom = document().items
        let items = page.items.enumerated().map { seat -> WheelItem in
            var item = seat.element
            if item.opens == nil, let shortcut = custom["\(page.id).\(seat.offset)"] {
                item.label = shortcut.label
                item.action = .keys([shortcut.keys])
            }
            return item
        }
        return WheelPage(id: page.id, title: page.title, items: items, leave: page.leave)
    }
}

/// What the Pencil or finger is over.
enum WheelTarget: Equatable {
    case hub
    case seat(Int)
    case outside
}

/// Seats are spread on a circle, the first one at the top, clockwise.
enum WheelGeometry {
    static let radius: CGFloat = 132
    static let seat: CGFloat = 78
    static let hub: CGFloat = 52
    static var extent: CGFloat { radius + seat / 2 + 16 }

    static func offset(_ index: Int, of count: Int) -> CGSize {
        let angle = CGFloat(index) / CGFloat(max(1, count)) * 2 * .pi - .pi / 2
        return CGSize(width: cos(angle) * radius, height: sin(angle) * radius)
    }

    /// As in a marking menu, the direction chooses the seat: no need to reach the icon.
    static func target(at point: CGPoint, center: CGPoint, count: Int) -> WheelTarget {
        let x = point.x - center.x, y = point.y - center.y
        let distance = hypot(x, y)
        if distance <= hub { return .hub }
        if distance > radius + seat || count == 0 { return .outside }
        let turns = (atan2(y, x) + .pi / 2) / (2 * .pi)
        let index = Int((turns * CGFloat(count)).rounded())
        return .seat((index % count + count) % count)
    }

    /// Keeps the whole wheel on screen.
    static func clamp(_ point: CGPoint, in size: CGSize) -> CGPoint {
        func axis(_ value: CGFloat, _ length: CGFloat) -> CGFloat {
            length < extent * 2 ? length / 2 : min(max(value, extent), length - extent)
        }
        return CGPoint(x: axis(point.x, size.width), y: axis(point.y, size.height))
    }
}

/// Where the ring is and which section it shows.
struct WheelState: Equatable {
    var center: CGPoint
    var path: [String]
    /// End of the line drawn from the centre.
    var pointer: CGPoint?
    var highlight: Int?

    mutating func enter(_ page: String) {
        path.append(page)
        highlight = nil
    }

    /// Returns to the parent section and gives what leaving this one must do.
    mutating func back(in menu: WheelMenu) -> WheelAction? {
        guard path.count > 1, let left = path.popLast() else { return nil }
        highlight = nil
        return menu.pages[left]?.leave ?? .nothing
    }

    /// Follows a mode change made in the application, without pulling the user out of a sub-section.
    mutating func align(with menu: WheelMenu) {
        let extra = path.dropFirst(menu.start.count)
        let otherMode = extra.contains { menu.pages[$0]?.leave != .nothing }
        if !path.starts(with: menu.start) || otherMode { path = menu.start }
    }
}

private struct EditedSeat: Identifiable {
    let page: String
    let index: Int
    let item: WheelItem
    var id: String { "\(page).\(index)" }
}

struct WheelView: View {
    @ObservedObject var controller: InputController
    @State private var edited: EditedSeat?
    @State private var touched: Date?

    var body: some View {
        ZStack {
            if let wheel = controller.wheel, let page = controller.page {
                ring(wheel, page)
            }
        }
        .sheet(item: $edited) { seat in
            ShortcutEditor(item: seat.item) { item in
                WheelStore.save(item, page: seat.page, seat: seat.index)
                controller.refresh()
            }
        }
    }

    private func ring(_ wheel: WheelState, _ page: WheelPage) -> some View {
        let tint = controller.app.tint
        return ZStack {
            // Nothing reaches the PC while the ring is up.
            Color.black.opacity(0.22)
            Circle()
                .stroke(tint.opacity(0.35), lineWidth: 2)
                .frame(width: WheelGeometry.radius * 2, height: WheelGeometry.radius * 2)
                .position(wheel.center)
            line(wheel, tint: tint)
            hub(wheel, page, tint: tint)
                .position(wheel.center)
            ForEach(Array(page.items.enumerated()), id: \.offset) { index, item in
                let offset = WheelGeometry.offset(index, of: page.items.count)
                seat(item, tint: tint, highlighted: wheel.highlight == index, current: isCurrent(item))
                    .position(x: wheel.center.x + offset.width, y: wheel.center.y + offset.height)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { controller.choose(item) }
            }
        }
        .contentShape(Rectangle())
        .gesture(stroke(page))
        .onContinuousHover(coordinateSpace: .local) { phase in
            if case .active(let location) = phase { controller.point(at: location) }
        }
        .ignoresSafeArea()
        .transition(.opacity)
    }

    /// Tap a seat, or slide from the centre towards it. Holding a tool edits its shortcut.
    private func stroke(_ page: WheelPage) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if touched == nil { touched = value.time }
                controller.point(at: value.location)
            }
            .onEnded { value in
                let held = touched.map { value.time.timeIntervalSince($0) > 0.6 } ?? false
                touched = nil
                let still = hypot(value.translation.width, value.translation.height) < 10
                if held, still, case .seat(let index) = controller.target(at: value.location),
                   page.items.indices.contains(index), page.items[index].opens == nil {
                    edited = EditedSeat(page: page.id, index: index, item: page.items[index])
                } else {
                    controller.lift(at: value.location)
                }
            }
    }

    private func isCurrent(_ item: WheelItem) -> Bool {
        if case .command("brush", let name) = item.action { return name == controller.context?.brush }
        return false
    }

    /// The line from the centre to the Pencil, as in Maya.
    @ViewBuilder private func line(_ wheel: WheelState, tint: Color) -> some View {
        if let end = wheel.pointer {
            let x = end.x - wheel.center.x, y = end.y - wheel.center.y
            let distance = hypot(x, y)
            if distance > WheelGeometry.hub {
                let start = CGPoint(x: wheel.center.x + x / distance * WheelGeometry.hub,
                                    y: wheel.center.y + y / distance * WheelGeometry.hub)
                Path { path in
                    path.move(to: start)
                    path.addLine(to: end)
                }
                .stroke(tint, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                Circle().fill(Color.white).frame(width: 10, height: 10).position(end)
            }
        }
    }

    private func hub(_ wheel: WheelState, _ page: WheelPage, tint: Color) -> some View {
        VStack(spacing: 3) {
            if wheel.path.count > 1 {
                Image(systemName: "chevron.backward").font(.title3.weight(.bold))
                Text(page.title).font(.caption.weight(.semibold))
            } else {
                Text(controller.app.title).font(.headline)
                Image(systemName: "xmark").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(6)
        .foregroundStyle(.white)
        .frame(width: WheelGeometry.hub * 2, height: WheelGeometry.hub * 2)
        .background(Color(white: 0.09), in: Circle())
        .overlay(Circle().strokeBorder(tint, lineWidth: 3))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { controller.hubTapped() }
    }

    private func seat(_ item: WheelItem, tint: Color, highlighted: Bool, current: Bool) -> some View {
        VStack(spacing: 3) {
            Image(systemName: item.symbol).font(.title3.weight(.semibold))
            Text(item.label)
                .font(.caption2.weight(.semibold))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.65)
        }
        .padding(6)
        .frame(width: WheelGeometry.seat, height: WheelGeometry.seat)
        .foregroundStyle(.white)
        .background(tint, in: Circle())
        .brightness(highlighted ? 0.12 : 0)
        .overlay(Circle().strokeBorder(Color.white.opacity(highlighted || current ? 1 : 0.14),
                                       lineWidth: highlighted || current ? 3 : 1))
        .overlay(alignment: .bottom) {
            if item.opens != nil {
                Image(systemName: "chevron.compact.down").font(.caption.weight(.bold)).padding(.bottom, 3)
                    .foregroundStyle(.white.opacity(0.75))
            }
        }
        .scaleEffect(highlighted ? 1.14 : 1)
        .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
        .animation(.snappy(duration: 0.12), value: highlighted)
    }
}

/// Keys offered by the shortcut editor, with their Windows virtual-key codes.
enum ShortcutKeys {
    static let all: [(name: String, code: UInt16)] = {
        var list: [(name: String, code: UInt16)] = []
        for byte in Array(UInt8(65)...UInt8(90)) + Array(UInt8(48)...UInt8(57)) {
            list.append((String(Character(UnicodeScalar(byte))), UInt16(byte)))
        }
        for number in 1...12 { list.append(("F\(number)", UInt16(111 + number))) }
        list += [("Tab", 9), ("Space", 32), ("Enter", 13), ("Esc", 27), ("Delete", 46), ("Backspace", 8),
                 ("Home", 36), ("End", 35), ("Page ↑", 33), ("Page ↓", 34),
                 ("←", 37), ("↑", 38), ("→", 39), ("↓", 40), (",", 188), (".", 190)]
        for number in 0...9 { list.append(("Num \(number)", UInt16(96 + number))) }
        list.append(("Num .", 110))
        return list
    }()
}

private struct ShortcutEditor: View {
    @Environment(\.dismiss) private var dismiss
    let save: (WheelItem?) -> Void
    var conflicts: [[UInt16]: String] = [:]
    private var combination: [UInt16] {
        var codes: [UInt16] = []
        if control { codes.append(17) }
        if shift { codes.append(16) }
        if alt { codes.append(18) }
        return codes + [key]
    }
    private let symbol: String
    @State private var label: String
    @State private var control = false
    @State private var shift = false
    @State private var alt = false
    @State private var key: UInt16 = 65

    init(item: WheelItem, conflicts: [[UInt16]: String] = [:], save: @escaping (WheelItem?) -> Void) {
        self.save = save
        self.conflicts = conflicts
        symbol = item.symbol
        _label = State(initialValue: item.label)
        if case .keys(let steps) = item.action, steps.count == 1 {
            let codes = steps[0]
            _control = State(initialValue: codes.contains(17))
            _shift = State(initialValue: codes.contains(16))
            _alt = State(initialValue: codes.contains(18))
            _key = State(initialValue: codes.first { ![16, 17, 18].contains($0) } ?? 65)
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                if let other = conflicts[combination] {
                    Label("Déjà utilisé · " + other, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
                if [[18,9],[18,115],[17,27],[17,16,27]].contains(combination) {
                    Text("Raccourci système Windows").foregroundStyle(.orange)
                }
                TextField(localized("Nom", "Name"), text: $label)
                Toggle("Ctrl", isOn: $control)
                Toggle("Shift", isOn: $shift)
                Toggle("Alt", isOn: $alt)
                Picker(localized("Touche", "Key"), selection: $key) {
                    ForEach(ShortcutKeys.all, id: \.code) { Text($0.name).tag($0.code) }
                }
                Button(localized("Rétablir par défaut", "Restore default"), role: .destructive) {
                    save(nil)
                    dismiss()
                }
            }
            .navigationTitle(localized("Raccourci", "Shortcut"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(localized("Annuler", "Cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(localized("Enregistrer", "Save")) {
                        var codes: [UInt16] = []
                        if control { codes.append(17) }
                        if shift { codes.append(16) }
                        if alt { codes.append(18) }
                        codes.append(key)
                        save(WheelItem(label: label.isEmpty ? "?" : label, symbol: symbol, action: .keys([codes])))
                        dismiss()
                    }
                }
            }
        }
    }
}

/// The ring of one application, edited from the settings.
struct RingSettings: View {
    private struct Seat: Identifiable {
        let page: String
        let index: Int
        let item: WheelItem
        var id: String { "\(page).\(index)" }
    }

    @State private var app = CreativeApp.blender
    @State private var edited: Seat?
    @State private var revision = 0

    @State private var section = ""
    @State private var resetting = false

    private func conflicts(_ seat: Seat, _ menu: WheelMenu?) -> [[UInt16]: String] {
        guard let page = menu?.pages[seat.page] else { return [:] }
        var result: [[UInt16]: String] = [:]
        for (index, item) in WheelStore.applied(to: page).items.enumerated() where index != seat.index {
            if case .keys(let keys) = item.action, keys.count == 1 { result[keys[0]] = item.label }
        }
        return result
    }

    private func ring(_ page: WheelPage) -> some View {
        GeometryReader { proxy in
            let size = min(proxy.size.width, proxy.size.height)
            ZStack {
                Circle().stroke(app.tint.opacity(0.23), lineWidth: size * 0.17).frame(width: size * 0.71)
                Text(page.title).font(.headline).frame(width: size * 0.36)
                ForEach(Array(page.items.enumerated()), id: \.offset) { index, item in
                    let angle = Double(index) * 2 * Double.pi / Double(page.items.count)
                    Button {
                        if let target = item.opens { section = target }
                        else { edited = Seat(page: page.id, index: index, item: item) }
                    } label: {
                        VStack {
                            Image(systemName: item.symbol).font(.title2)
                            Text(item.label).font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.6)
                        }
                        .frame(width: min(96, size * 0.27), height: min(70, size * 0.23))
                        .background(app.tint.gradient, in: RoundedRectangle(cornerRadius: 18))
                        .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                    .offset(x: CGFloat(sin(angle)) * size * 0.35, y: -CGFloat(cos(angle)) * size * 0.35)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }.frame(height: 410)
    }

    var body: some View {
        let menu = WheelCatalog.menu(app: app, context: app == .blender ? AppContext(mode: "OBJECT") : nil, brushes: [])
        Form {
            Picker("Logiciel", selection: $app) {
                ForEach(CreativeApp.allCases.filter { $0 != .other }) { Text($0.title).tag($0) }
            }
            if let menu, let original = menu.pages[section] ?? menu.pages[menu.order.first ?? ""] {
                let page = WheelStore.applied(to: original)
                Picker("Section", selection: Binding(get: { page.id }, set: { section = $0 })) {
                    ForEach(menu.order, id: \.self) { id in Text(menu.pages[id]?.title ?? id).tag(id) }
                }
                ring(page)
            }
            Button("Réinitialiser toutes les roues", role: .destructive) { resetting = true }
        }
        .id(revision)
        .navigationTitle("Roue des outils")
        .confirmationDialog("Effacer les personnalisations de ce PC ?", isPresented: $resetting) {
            Button("Réinitialiser", role: .destructive) { WheelStore.reset(); revision += 1 }
        }
        .sheet(item: $edited) { seat in
            ShortcutEditor(item: seat.item, conflicts: conflicts(seat, menu)) { item in
                WheelStore.save(item, page: seat.page, seat: seat.index)
                revision += 1
            }
        }
    }
}

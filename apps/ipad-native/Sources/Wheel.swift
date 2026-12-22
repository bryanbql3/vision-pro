import SwiftUI

/// The application the wheel and the toolbar are shaped for.
enum CreativeApp: String, CaseIterable, Identifiable {
    case blender, maya, zbrush, photoshop, other

    var id: String { rawValue }
    var title: String {
        switch self {
        case .blender: return "Blender"
        case .maya: return "Maya"
        case .zbrush: return "ZBrush"
        case .photoshop: return "Photoshop"
        case .other: return localized("Bureau", "Desktop")
        }
    }

    /// `choice` is the setting ("auto" or a forced application), `detected` what the PC reports.
    static func current(choice: String, detected: CreativeApp?) -> CreativeApp {
        CreativeApp(rawValue: choice) ?? detected ?? .other
    }

    var frameKeys: [UInt16] {
        switch self {
        case .maya, .zbrush: return [70]
        case .photoshop: return [17, 48]
        case .blender, .other: return [110]
        }
    }

    var undoKeys: [UInt16] { [17, 90] }
    var redoKeys: [UInt16] {
        switch self {
        case .blender, .zbrush, .photoshop: return [17, 16, 90]
        case .maya, .other: return [17, 89]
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
    case undo, redo, eraser
}

struct WheelItem: Codable, Equatable {
    var label: String
    var symbol: String?
    var action: WheelAction

    static func key(_ label: String, _ keys: [UInt16], _ symbol: String? = nil) -> WheelItem {
        WheelItem(label: label, symbol: symbol, action: .keys([keys]))
    }

    static func typed(_ label: String, _ letters: String) -> WheelItem {
        WheelItem(label: label, symbol: nil, action: .keys(letters.utf8.map { [UInt16($0)] }))
    }

    static func brush(_ name: String) -> WheelItem {
        WheelItem(label: name, symbol: nil, action: .command("brush", name))
    }
}

struct WheelPage: Equatable {
    let id: String
    let title: String
    let items: [WheelItem]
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

enum WheelCatalog {
    static let sculptBrushes = ["Draw", "Clay Strips", "Smooth", "Grab", "Inflate/Deflate",
                                "Crease Polish", "Flatten/Contrast", "Mask"]

    /// The pages of the wheel, the most useful one for the current mode first.
    static func pages(app: CreativeApp, context: AppContext?, brushes: [String]) -> [WheelPage] {
        switch app {
        case .blender: return blender(context, brushes)
        case .maya: return [mayaComponents, mayaTools]
        case .zbrush: return [zbrushBrushes, zbrushTools]
        case .photoshop: return [photoshop, general]
        case .other: return [general]
        }
    }

    private static func blender(_ context: AppContext?, _ brushes: [String]) -> [WheelPage] {
        // With the add-on the PC switches by itself; without it the keys do the same job.
        let linked = context != nil
        func mode(_ label: String, _ value: String, _ symbol: String) -> WheelItem {
            linked ? WheelItem(label: label, symbol: symbol, action: .command("mode", value))
                   : .key(label, [9], symbol)
        }
        func select(_ label: String, _ value: String, _ key: UInt16, _ symbol: String) -> WheelItem {
            linked ? WheelItem(label: label, symbol: symbol, action: .command("select", value))
                   : .key(label, [key], symbol)
        }
        let object = WheelPage(id: "blender.object", title: localized("Objet", "Object"), items: [
            mode(localized("Édition", "Edit"), "EDIT", "point.3.connected.trianglepath.dotted"),
            .key(localized("Déplacer", "Move"), [71], "arrow.up.and.down.and.arrow.left.and.right"),
            .key(localized("Tourner", "Rotate"), [82], "arrow.triangle.2.circlepath"),
            .key(localized("Échelle", "Scale"), [83], "arrow.up.left.and.arrow.down.right"),
            .key(localized("Cadrer", "Frame"), [110], "viewfinder"),
            .key(localized("Dupliquer", "Duplicate"), [16, 68], "plus.square.on.square"),
            .key(localized("Supprimer", "Delete"), [88], "trash"),
            linked ? mode("Sculpt", "SCULPT", "hand.draw") : .key(localized("Ajouter", "Add"), [16, 65], "plus")
        ])
        let edit = WheelPage(id: "blender.edit", title: localized("Édition", "Edit"), items: [
            select("Vertex", "VERT", 49, "smallcircle.filled.circle"),
            select("Edge", "EDGE", 50, "line.diagonal"),
            select("Face", "FACE", 51, "square.fill"),
            .key("Extrude", [69], "arrow.up.square"),
            .key("Inset", [73], "square.inset.filled"),
            .key("Bevel", [17, 66], "app"),
            .key("Loop cut", [17, 82], "square.split.1x2"),
            mode(localized("Objet", "Object"), "OBJECT", "cube")
        ])
        let names = brushes.isEmpty ? sculptBrushes : brushes
        let paint = WheelPage(id: "blender.brushes.\(context?.mode ?? "SCULPT")",
                              title: localized("Brosses", "Brushes"), items: names.map(WheelItem.brush))
        guard let context else {
            // Without the add-on brushes cannot be chosen by name: only the two working pages.
            return [object, edit]
        }
        switch context.mode {
        case "EDIT_MESH": return [edit, object]
        case "SCULPT": return [paint, object]
        case let other where other.hasPrefix("PAINT"):
            return brushes.isEmpty ? [object] : [paint, object]
        default: return [object, edit]
        }
    }

    private static var mayaComponents: WheelPage {
        WheelPage(id: "maya.components", title: localized("Composants", "Components"), items: [
            .key(localized("Objet", "Object"), [119], "cube"),
            .key("Vertex", [120], "smallcircle.filled.circle"),
            .key("Edge", [121], "line.diagonal"),
            .key("Face", [122], "square.fill"),
            .key("Extrude", [17, 69], "arrow.up.square"),
            .key("Smooth", [51], "circle"),
            .key("Cage", [49], "square.grid.3x3"),
            .key(localized("Cadrer", "Frame"), [70], "viewfinder")
        ])
    }

    private static var mayaTools: WheelPage {
        WheelPage(id: "maya.tools", title: localized("Outils", "Tools"), items: [
            .key(localized("Sélection", "Select"), [81], "cursorarrow"),
            .key(localized("Déplacer", "Move"), [87], "arrow.up.and.down.and.arrow.left.and.right"),
            .key(localized("Tourner", "Rotate"), [69], "arrow.triangle.2.circlepath"),
            .key(localized("Échelle", "Scale"), [82], "arrow.up.left.and.arrow.down.right"),
            .key(localized("Grouper", "Group"), [17, 71], "square.stack"),
            .key(localized("Dupliquer", "Duplicate"), [17, 68], "plus.square.on.square"),
            .key(localized("Répéter", "Repeat"), [71], "repeat"),
            .key(localized("Supprimer", "Delete"), [46], "trash")
        ])
    }

    private static var zbrushBrushes: WheelPage {
        WheelPage(id: "zbrush.brushes", title: localized("Brosses", "Brushes"), items: [
            .typed("Standard", "BST"), .typed("ClayBuildup", "BCB"), .typed("Move", "BMV"),
            .typed("DamStandard", "BDS"), .typed("hPolish", "BHP"), .typed("TrimDynamic", "BTD"),
            .typed("Inflate", "BIN"), .typed("SnakeHook", "BSH")
        ])
    }

    private static var zbrushTools: WheelPage {
        WheelPage(id: "zbrush.tools", title: localized("Outils", "Tools"), items: [
            .key("Draw", [81], "paintbrush.pointed"),
            .key("Move", [87], "arrow.up.and.down.and.arrow.left.and.right"),
            .key("Scale", [69], "arrow.up.left.and.arrow.down.right"),
            .key("Rotate", [82], "arrow.triangle.2.circlepath"),
            .key(localized("Cadrer", "Frame"), [70], "viewfinder"),
            .key("PolyFrame", [16, 70], "square.grid.3x3"),
            .key("Solo", [17, 16, 83], "circle.dashed"),
            .key("Mask off", [17, 16, 65], "theatermasks")
        ])
    }

    private static var photoshop: WheelPage {
        WheelPage(id: "photoshop", title: localized("Outils", "Tools"), items: [
            .key(localized("Pinceau", "Brush"), [66], "paintbrush.pointed"),
            .key(localized("Gomme", "Eraser"), [69], "eraser"),
            .key(localized("Déplacer", "Move"), [86], "arrow.up.and.down.and.arrow.left.and.right"),
            .key("Lasso", [76], "lasso"),
            .key(localized("Transformer", "Transform"), [17, 84], "crop.rotate"),
            .key(localized("Pipette", "Eyedropper"), [73], "eyedropper"),
            .key(localized("Ajuster", "Fit"), [17, 48], "viewfinder"),
            .key(localized("Désélect.", "Deselect"), [17, 68], "rectangle.dashed")
        ])
    }

    private static var general: WheelPage {
        WheelPage(id: "general", title: localized("Général", "General"), items: [
            WheelItem(label: localized("Annuler", "Undo"), symbol: "arrow.uturn.backward", action: .undo),
            WheelItem(label: localized("Rétablir", "Redo"), symbol: "arrow.uturn.forward", action: .redo),
            .key(localized("Copier", "Copy"), [17, 67], "doc.on.doc"),
            .key(localized("Coller", "Paste"), [17, 86], "doc.on.clipboard"),
            .key(localized("Enregistrer", "Save"), [17, 83], "square.and.arrow.down"),
            .key(localized("Entrée", "Enter"), [13], "return"),
            .key(localized("Échap", "Escape"), [27], "escape"),
            .key(localized("Supprimer", "Delete"), [46], "trash")
        ])
    }
}

/// The user's own shortcuts, one per seat of a wheel page.
enum WheelStore {
    private static let key = "wheelCustom"

    static func all() -> [String: WheelItem] {
        guard let data = UserDefaults.standard.data(forKey: key) else { return [:] }
        return (try? JSONDecoder().decode([String: WheelItem].self, from: data)) ?? [:]
    }

    static func save(_ item: WheelItem?, page: String, seat: Int) {
        var items = all()
        items["\(page).\(seat)"] = item
        UserDefaults.standard.set(try? JSONEncoder().encode(items), forKey: key)
    }

    static func reset() { UserDefaults.standard.removeObject(forKey: key) }

    static func applied(to page: WheelPage) -> WheelPage {
        let custom = all()
        let items = page.items.enumerated().map { custom["\(page.id).\($0.offset)"] ?? $0.element }
        return WheelPage(id: page.id, title: page.title, items: items)
    }
}

/// Seats are spread on a circle, the first one at the top, clockwise.
enum WheelGeometry {
    static let radius: CGFloat = 128
    static let seat: CGFloat = 78
    static var extent: CGFloat { radius + seat / 2 + 12 }

    static func offset(_ index: Int, of count: Int) -> CGSize {
        let angle = CGFloat(index) / CGFloat(max(1, count)) * 2 * .pi - .pi / 2
        return CGSize(width: cos(angle) * radius, height: sin(angle) * radius)
    }

    /// The seat under `point` for a wheel centred on `center`.
    static func index(at point: CGPoint, center: CGPoint, count: Int) -> Int? {
        (0..<count).first {
            let offset = offset($0, of: count)
            return hypot(point.x - center.x - offset.width, point.y - center.y - offset.height) <= seat / 2 + 8
        }
    }

    /// Keeps the whole wheel on screen.
    static func clamp(_ point: CGPoint, in size: CGSize) -> CGPoint {
        func axis(_ value: CGFloat, _ length: CGFloat) -> CGFloat {
            length < extent * 2 ? length / 2 : min(max(value, extent), length - extent)
        }
        return CGPoint(x: axis(point.x, size.width), y: axis(point.y, size.height))
    }
}

/// Where the wheel is and which page it shows.
struct WheelState: Equatable {
    var center: CGPoint
    var page = 0
    var highlight: Int?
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

    var body: some View {
        if let wheel = controller.wheel {
            let pages = controller.pages
            let page = pages[wheel.page % pages.count]
            ZStack {
                // Touching outside closes, and nothing reaches the PC while the wheel is up.
                Color.black.opacity(0.18)
                    .contentShape(Rectangle())
                    .onTapGesture { controller.closeWheel() }
                ZStack {
                    centre(page, pages: pages.count)
                    ForEach(Array(page.items.enumerated()), id: \.offset) { index, item in
                        seat(item, highlighted: wheel.highlight == index || isCurrent(item))
                            .offset(WheelGeometry.offset(index, of: page.items.count))
                            .onTapGesture { controller.choose(item) }
                            .onLongPressGesture { edited = EditedSeat(page: page.id, index: index, item: item) }
                            .accessibilityElement(children: .combine)
                            .accessibilityAddTraits(.isButton)
                    }
                }
                .position(wheel.center)
            }
            .ignoresSafeArea()
            .transition(.opacity)
            .sheet(item: $edited) { seat in
                ShortcutEditor(item: seat.item) { item in
                    WheelStore.save(item, page: seat.page, seat: seat.index)
                    controller.refresh()
                }
            }
        }
    }

    private func isCurrent(_ item: WheelItem) -> Bool {
        if case .command("brush", let name) = item.action { return name == controller.context?.brush }
        return false
    }

    private func centre(_ page: WheelPage, pages: Int) -> some View {
        Button { controller.nextPage() } label: {
            VStack(spacing: 2) {
                Text(controller.app.title).font(.caption2).foregroundStyle(.secondary)
                Text(page.title).font(.headline)
                if pages > 1 { Image(systemName: "arrow.left.arrow.right").font(.caption2) }
            }
            .foregroundStyle(.white)
            .frame(width: 108, height: 108)
            .background(.ultraThinMaterial, in: Circle())
        }
        .buttonStyle(.plain)
        .hoverEffect(.lift)
    }

    private func seat(_ item: WheelItem, highlighted: Bool) -> some View {
        VStack(spacing: 3) {
            if let symbol = item.symbol { Image(systemName: symbol).font(.title3) }
            Text(item.label)
                .font(.caption2.weight(.semibold))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
        }
        .padding(6)
        .frame(width: WheelGeometry.seat, height: WheelGeometry.seat)
        .foregroundStyle(highlighted ? Color.black : Color.white)
        .background(highlighted ? AnyShapeStyle(Color.white) : AnyShapeStyle(.ultraThinMaterial), in: Circle())
        .overlay(Circle().strokeBorder(Color.white.opacity(0.12)))
        .contentShape(Circle())
        .hoverEffect(.lift)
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
                 ("Home", 36), ("Num .", 110)]
        return list
    }()
}

private struct ShortcutEditor: View {
    @Environment(\.dismiss) private var dismiss
    let save: (WheelItem?) -> Void
    @State private var label: String
    @State private var control = false
    @State private var shift = false
    @State private var alt = false
    @State private var key: UInt16 = 65

    init(item: WheelItem, save: @escaping (WheelItem?) -> Void) {
        self.save = save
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
                        save(WheelItem(label: label.isEmpty ? "?" : label, symbol: nil, action: .keys([codes])))
                        dismiss()
                    }
                }
            }
        }
    }
}

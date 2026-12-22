import UIKit

/// Finger navigation in a 3D application: one finger selects with a box, two move the view,
/// three turn around it, a pinch zooms.
struct FingerGestures {
    enum Kind: Equatable { case select, orbit, pan, zoom }

    enum Command: Equatable {
        case click(CGPoint)
        case begin(Kind, CGPoint)
        case move(CGPoint)
        case end(Kind, CGPoint)
        case zoom(Int, CGPoint)
    }

    /// Travel before a touch counts as a gesture: fingers never land at the same instant.
    static let slop: CGFloat = 10
    /// Change of finger spread for one wheel notch.
    static let notch: CGFloat = 22

    private var points: [Int: CGPoint] = [:]
    private var starts: [Int: CGPoint] = [:]
    private var origin = CGPoint.zero
    private var spread: CGFloat = 0
    private var anchor = CGPoint.zero
    private var kind: Kind?
    private var most = 0
    /// A gesture ended: the fingers still down are ignored until all are lifted.
    private var spent = false

    var isIdle: Bool { points.isEmpty }

    private var centre: CGPoint {
        let count = CGFloat(max(1, points.count))
        return CGPoint(x: points.values.reduce(0) { $0 + $1.x } / count,
                       y: points.values.reduce(0) { $0 + $1.y } / count)
    }

    private var radius: CGFloat {
        let middle = centre
        return points.values.reduce(0) { $0 + hypot($1.x - middle.x, $1.y - middle.y) }
            / CGFloat(max(1, points.count))
    }

    mutating func begin(_ id: Int, at point: CGPoint) {
        points[id] = point
        starts[id] = point
        most = max(most, points.count)
        if kind == nil {
            origin = centre
            spread = radius
        }
    }

    /// Both fingers travelled the same way: they drag the view, they do not pinch.
    private var together: Bool {
        let moves = points.compactMap { id, point in
            starts[id].map { CGVector(dx: point.x - $0.x, dy: point.y - $0.y) }
        }
        guard moves.count == 2, moves.allSatisfy({ hypot($0.dx, $0.dy) > 4 }) else { return false }
        return moves[0].dx * moves[1].dx + moves[0].dy * moves[1].dy > 0
    }

    /// Takes every finger that moved in one event at once.
    mutating func move(_ updates: [Int: CGPoint]) -> [Command] {
        for (id, point) in updates where points[id] != nil { points[id] = point }
        if spent { return [] }
        let now = centre
        if let kind {
            if kind == .zoom {
                var steps = 0
                while radius - spread >= Self.notch { spread += Self.notch; steps += 1 }
                while spread - radius >= Self.notch { spread -= Self.notch; steps -= 1 }
                return steps == 0 ? [] : [.zoom(steps, anchor)]
            }
            anchor = now
            return [.move(now)]
        }
        let travel = hypot(now.x - origin.x, now.y - origin.y)
        let pinch = abs(radius - spread) * 2
        var chosen: Kind?
        if points.count == 1, most == 1, travel > Self.slop {
            chosen = .select
        } else if points.count == 2, most == 2 {
            if together {
                if travel > Self.slop { chosen = .pan }
            } else if pinch > Self.slop * 2 {
                chosen = .zoom
                spread = radius
            }
        } else if points.count >= 3, travel > Self.slop {
            chosen = .orbit
        }
        guard let chosen else { return [] }
        kind = chosen
        anchor = now
        if chosen == .zoom { return [] }
        return [.begin(chosen, origin), .move(now)]
    }

    mutating func end(_ id: Int, cancelled: Bool = false) -> [Command] {
        guard let point = points[id] else { return [] }
        var commands: [Command] = []
        if let kind {
            if kind != .zoom { commands.append(.end(kind, anchor)) }
            self.kind = nil
            spent = true
        } else if !spent, most == 1, !cancelled {
            commands.append(.click(point))
        }
        points[id] = nil
        starts[id] = nil
        if points.isEmpty {
            most = 0
            spent = false
        }
        return commands
    }

    /// Releases whatever is held, e.g. when the Pencil arrives.
    mutating func cancel() -> [Command] {
        var commands: [Command] = []
        if let kind, kind != .zoom { commands.append(.end(kind, anchor)) }
        self = FingerGestures()
        return commands
    }

    /// The mouse button and keys each gesture stands for.
    static func binding(_ kind: Kind, app: CreativeApp) -> (button: UInt8, keys: [UInt16]) {
        let left: UInt8 = 0, middle: UInt8 = 2
        let shift: UInt16 = 16, alt: UInt16 = 18
        switch (kind, app) {
        case (.orbit, .maya): return (left, [alt])
        case (.pan, .maya): return (middle, [alt])
        case (.orbit, _): return (middle, [])
        case (.pan, _): return (middle, [shift])
        default: return (left, [])
        }
    }
}

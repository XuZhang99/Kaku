import CoreGraphics
import Foundation

enum SplitAxis: String, Codable, CaseIterable {
    case right = "Split right", below = "Split below"
    var symbol: String { self == .right ? "rectangle.split.2x1" : "rectangle.split.1x2" }
}

// A terminal view has precisely one parent. Layouts refer to tabs by ID, never
// by their changing sidebar index. "local" is the unique local terminal.
indirect enum PaneTree: Codable, Equatable {
    case leaf(String)
    case split(SplitAxis, Double, PaneTree, PaneTree)

    static let localID = "local"
    static let maximumPanes = 6
    static let gap: CGFloat = 8

    var ids: [String] {
        switch self {
        case .leaf(let id): return [id]
        case .split(_, _, let a, let b): return a.ids + b.ids
        }
    }

    var valid: Bool {
        guard ids.count <= Self.maximumPanes, Set(ids).count == ids.count else { return false }
        switch self {
        case .leaf(let id): return id == Self.localID || UUID(uuidString: id) != nil
        case .split(_, let fraction, let a, let b): return (0.1...0.9).contains(fraction) && a.valid && b.valid
        }
    }

    func replacing(_ id: String, by node: PaneTree) -> PaneTree {
        switch self {
        case .leaf(let key): return key == id ? node : self
        case .split(let axis, let ratio, let a, let b):
            return .split(axis, ratio, a.replacing(id, by: node), b.replacing(id, by: node))
        }
    }

    func removing(_ id: String) -> PaneTree? {
        switch self {
        case .leaf(let key): return key == id ? nil : self
        case .split(let axis, let ratio, let a, let b):
            guard let first = a.removing(id) else { return b }
            guard let second = b.removing(id) else { return a }
            return .split(axis, ratio, first, second)
        }
    }

    func remap(_ mapping: [String: String]) -> PaneTree {
        switch self {
        case .leaf(let key): return .leaf(mapping[key] ?? key)
        case .split(let axis, let ratio, let a, let b):
            return .split(axis, ratio, a.remap(mapping), b.remap(mapping))
        }
    }

    func resized(_ divider: Int, fraction: Double, at index: Int = 1) -> PaneTree {
        guard case .split(let axis, let ratio, let a, let b) = self else { return self }
        if index == divider { return .split(axis, min(0.9, max(0.1, fraction)), a, b) }
        return .split(axis, ratio, a.resized(divider, fraction: fraction, at: 2 * index),
                      b.resized(divider, fraction: fraction, at: 2 * index + 1))
    }

    struct Pane: Identifiable {
        let id: String
        let rect: CGRect
    }
    struct Divider: Identifiable {
        let id: Int
        let axis: SplitAxis
        let rect: CGRect
        let container: CGRect
        func fraction(at point: CGPoint) -> Double {
            let x = point.x - container.minX
            let y = point.y - container.minY
            let size = axis == .right ? container.width : container.height
            return ((axis == .right ? x : y) - gap / 2) / max(1, size - gap)
        }
    }
    struct Plan {
        var panes: [Pane] = []
        var dividers: [Divider] = []
    }

    private var minimum: CGSize {
        switch self {
        case .leaf: return CGSize(width: 212, height: 116)
        case .split(let axis, _, let a, let b):
            let x = a.minimum, y = b.minimum
            return axis == .right ?
                CGSize(width: x.width + Self.gap + y.width, height: max(x.height, y.height)) :
                CGSize(width: max(x.width, y.width), height: x.height + Self.gap + y.height)
        }
    }

    func plan(_ size: CGSize, active: String, maximize: Bool) -> Plan {
        let bounds = CGRect(origin: .zero, size: size)
        guard !maximize, size.width >= minimum.width, size.height >= minimum.height else {
            return Plan(panes: [Pane(id: active, rect: bounds)])
        }
        var result = Plan()
        arrange(bounds, index: 1, in: &result)
        return result
    }

    private func arrange(_ rect: CGRect, index: Int, in result: inout Plan) {
        switch self {
        case .leaf(let id):
            result.panes.append(Pane(id: id, rect: rect))
        case .split(let axis, let ratio, let a, let b):
            let right = axis == .right
            let span = (right ? rect.width : rect.height) - Self.gap
            let leading = right ? a.minimum.width : a.minimum.height
            let trailing = right ? b.minimum.width : b.minimum.height
            let length = max(leading, min(span - trailing, (span * ratio).rounded()))
            let edge: CGRectEdge = right ? .minXEdge : .minYEdge
            let (first, rest) = rect.divided(atDistance: length, from: edge)
            let (bar, second) = rest.divided(atDistance: Self.gap, from: edge)
            result.dividers.append(Divider(id: index, axis: axis, rect: bar, container: rect))
            a.arrange(first, index: 2 * index, in: &result)
            b.arrange(second, index: 2 * index + 1, in: &result)
        }
    }
}

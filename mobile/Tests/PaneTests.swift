import CoreGraphics
import Foundation

@main enum PaneTests {
    static func main() throws {
        let a = UUID().uuidString, b = UUID().uuidString, c = UUID().uuidString
        let grid = PaneTree.split(.right, 0.5, .leaf(a), .split(.below, 0.4, .leaf(b), .leaf(c)))
        precondition(grid.valid && grid.ids == [a, b, c])
        precondition(!grid.replacing(b, by: .leaf(a)).valid)
        let data = try JSONEncoder().encode(grid)
        let decoded = try JSONDecoder().decode(PaneTree.self, from: data)
        precondition(decoded == grid)
        let area = CGSize(width: 1024, height: 740)
        let layout = grid.plan(area, active: c, maximize: false)
        precondition(layout.panes.count == 3 && layout.dividers.count == 2)
        let right = layout.dividers[1]
        let fraction = right.fraction(at: CGPoint(x: right.rect.midX, y: right.rect.midY))
        precondition(abs(fraction - 0.4) < 0.002)
        let dragged = grid.resized(right.id, fraction: 0.75).plan(area, active: c, maximize: false)
        precondition(dragged.panes[0].rect == layout.panes[0].rect)
        precondition(dragged.panes[1].rect.height == 549)
        precondition(dragged.panes[2].rect.height == 183)
        precondition(dragged.panes[2].rect.maxY == area.height)
        precondition(grid.resized(1, fraction: -1).plan(area, active: b, maximize: false).panes[0].rect.width >= 212)
        precondition(grid.removing(a) == .split(.below, 0.4, .leaf(b), .leaf(c)))
        precondition(grid.removing(c)?.removing(b) == .leaf(a))
        precondition(grid.remap([a: PaneTree.localID]).ids == [PaneTree.localID, b, c])
        let narrow = grid.plan(CGSize(width: 390, height: 770), active: b, maximize: false)
        precondition(narrow.panes.map(\.id) == [b] && narrow.dividers.isEmpty)
        precondition(grid.plan(area, active: a, maximize: true).panes.map(\.id) == [a])
        print("PASS: nested panes, divider drag, zoom, compact mode, pruning and persistence")
    }
}

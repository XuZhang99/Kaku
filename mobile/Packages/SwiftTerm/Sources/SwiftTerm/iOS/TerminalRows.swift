#if os(iOS) || os(visionOS)
import UIKit

/// Reuse the pixels of rows that merely moved. UIScrollView can then move
/// their layers by a fraction of a cell between terminal updates.
@MainActor
final class TerminalRows {
    private final class Row: UIView {
        // Font fallbacks and box strokes can extend beyond a cell. Paint
        // those edges over the adjacent row, as the continuous renderer does.
        static let overhang: CGFloat = 1
        var index = 0
        var line: BufferLine?
        var generation: UInt64 = 0
        var pixels: Pixels?

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            isAccessibilityElement = false
            isOpaque = false
        }

        required init?(coder: NSCoder) { nil }

        override func draw(_ rect: CGRect) {
            guard let view = superview as? TerminalView, let context = UIGraphicsGetCurrentContext() else { return }
            // Composite the body against its real background, leaving just
            // the overlap transparent so adjacent glyphs can meet.
            view.effectiveNativeBackgroundColor.setFill()
            context.fill(bounds.insetBy(dx: 0, dy: 2 * Self.overhang))
            context.translateBy(x: 0, y: Self.overhang)
            context.scaleBy(x: 1, y: -1)
            context.translateBy(x: 0, y: -view.frame.height)
            view.drawTerminalContents(dirtyRect: bounds, context: context, bufferOffset: index, onlyRow: index)
        }
    }

    // A TUI may repaint the same text in entirely different BufferLines.
    // Compare cell contents including styles before reusing a backing layer.
    private struct Pixels: Hashable {
        let cells: [CharData]
        let paragraph: Int
        let hint: Int

        init(_ line: BufferLine, paragraph: Int) {
            self.paragraph = paragraph
            cells = line.getData()
            var hasher = Hasher()
            for cell in cells { hasher.combine(cell.code) }
            hint = hasher.finalize()
        }

        func hash(into hasher: inout Hasher) {
            hasher.combine(hint)
            hasher.combine(paragraph)
        }

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.hint == rhs.hint && lhs.paragraph == rhs.paragraph && lhs.cells.elementsEqual(rhs.cells) {
                $0.code == $1.code && $0.width == $1.width && $0.attribute == $1.attribute && $0.payload.code == $1.payload.code
            }
        }
    }

    private var visible: [Int: Row] = [:]
    private var range = 0..<0
    var active: Bool { !visible.isEmpty }

    func clear() {
        for row in visible.values { row.removeFromSuperview() }
        visible.removeAll()
        range = 0..<0
    }

    /// Returns false for content requiring one continuous drawing surface,
    /// including selection handles, inline images and double-height glyphs.
    func layout(in view: TerminalView, outputChanged: Bool) -> Bool {
        guard let terminal = view.terminal else { return false }
        let buffer = terminal.displayBuffer
        let height = view.cellDimension.height
        let bounds = view.bounds
        guard view.window != nil, bounds.width > 0, bounds.height > 0, height > 0,
              !view.selection.active, view.linkHighlightRange == nil, view.textBlinkVisible,
              view.effectiveNativeBackgroundColor.cgColor.alpha == 1,
              terminal.kittyGraphicsState.placementsByKey.isEmpty else { return false }
        let start = max(0, Int(floor(bounds.minY / height)) - 1)
        let end = min(buffer.lines.count, Int(ceil(bounds.maxY / height)) + 1)
        guard start < end else { return false }
        let next = start..<end
        if !outputChanged && next == range { return true }

        var keep = [Int: Row]()
        var pending = [(Int, BufferLine, Pixels)]()
        keep.reserveCapacity(next.count)
        for index in next {
            let line = buffer.lines[index]
            guard line.renderMode == .single, line.images == nil, line.bidiState == .default else { return false }
            let wrapped = line.isWrapped || (index+1 < buffer.lines.count && buffer.lines[index+1].isWrapped)
            let paragraph = wrapped ? TerminalBidi.layoutRevision(row: index, buffer: buffer,
                maximumRows: terminal.options.maximumBidiParagraphRows) : 0
            if let row = visible[index], row.line === line, row.generation == line.generation,
               row.pixels?.paragraph == paragraph {
                keep[index] = row
            } else {
                pending.append((index, line, Pixels(line, paragraph: paragraph)))
            }
        }

        // Match moved rows before recycling the leftovers for new text.
        var available: [Pixels: [Row]] = [:]
        for (index, row) in visible where keep[index] == nil {
            if let pixels = row.pixels { available[pixels, default: []].append(row) }
        }
        var paint = [(Int, BufferLine, Pixels)]()
        func place(_ row: Row, _ index: Int, _ line: BufferLine) {
            row.index = index
            row.line = line
            row.generation = line.generation
            // Later rows paint last. Keep the whole stack below UIKit's
            // cursor and scroll indicators, regardless of layer reuse order.
            row.layer.zPosition = -1 / CGFloat(index + 1)
            row.frame = CGRect(x: 0, y: CGFloat(index) * height - Row.overhang,
                               width: bounds.width, height: height + 2 * Row.overhang)
            keep[index] = row
        }
        for (index, line, pixels) in pending {
            if let row = available[pixels]?.popLast() {
                place(row, index, line)
            } else {
                paint.append((index, line, pixels))
            }
        }
        var spare = available.values.flatMap { $0 }
        for (index, line, pixels) in paint {
            let row = spare.popLast() ?? Row(frame: .zero)
            row.pixels = pixels
            place(row, index, line)
            if row.superview == nil { view.insertSubview(row, at: 0) }
            row.setNeedsDisplay()
        }
        for row in spare { row.removeFromSuperview() }
        visible = keep
        range = next
        return true
    }
}
#endif

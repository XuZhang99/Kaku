// Compiled into the simulator test copy of SwiftTerm only. Compare actual
// row layers with the continuous drawing path on the same screen and font.
import UIKit

extension TerminalView {
    @MainActor public func checkRowRendering() async -> Bool {
        guard let window else { return false }
        let frame = CGRect(x: 0, y: 0, width: 300, height: 200)
        let view = TerminalView(frame: frame, font: .monospacedSystemFont(ofSize: 16, weight: .regular))
        view.lineSpacing = 1.26
        view.nativeBackgroundColor = .white
        view.layer.backgroundColor = UIColor.white.cgColor
        view.nativeForegroundColor = .black
        view.showsVerticalScrollIndicator = false
        view.showsHorizontalScrollIndicator = false
        window.addSubview(view)
        defer { view.removeFromSuperview(); view.updateUiClosed() }
        let format = UIGraphicsImageRendererFormat()
        format.scale = window.screen.scale
        format.opaque = true
        format.preferredRange = .standard
        let renderer = UIGraphicsImageRenderer(size: frame.size, format: format)
        let csi = "\u{1b}["
        let lines = ["◀  终端  👩🏻‍🔬", "╭────┬────╮", "│  カ  🧑‍💻  │", "╰────┴────╯", "  \(csi)7m inverse \(csi)0m  \(csi)3mitalic\(csi)0m"]
        for text in [
            "\(csi)?1049h\(csi)?25l\(csi)2J\(csi)H" + lines.joined(separator: "\r\n"),
            "\(csi)1S\(csi)5;1H\(csi)2K   replaced 行",
            "\(csi)2;1H\(csi)2K\(csi)32m╭───╮\(csi)0m"
        ] {
            view.feed(text: text)
            view.updateDisplay()
            view.layoutIfNeeded()
            try? await Task.sleep(for: .milliseconds(100))
            let actual = renderer.image { view.layer.render(in: $0.cgContext) }
            let reference = renderer.image { image in
                let context = image.cgContext
                view.effectiveNativeBackgroundColor.setFill()
                context.fill(frame)
                context.scaleBy(x: 1, y: -1)
                context.translateBy(x: 0, y: -frame.height)
                view.drawTerminalContents(dirtyRect: frame, context: context, bufferOffset: 0)
            }
            guard let a = actual.cgImage?.dataProvider?.data, let b = reference.cgImage?.dataProvider?.data,
                  CFDataGetLength(a) == CFDataGetLength(b),
                  let lhs = CFDataGetBytePtr(a), let rhs = CFDataGetBytePtr(b) else { return false }
            // Transparent edge blending may round by one channel level.
            var ink = 0
            for i in 0..<CFDataGetLength(a) {
                if rhs[i] < 128 { ink += 1 }
                if abs(Int(lhs[i]) - Int(rhs[i])) > 2 { return false }
            }
            if ink < 500 { return false }
        }
        return true
    }
}

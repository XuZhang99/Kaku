import SwiftUI
import SwiftTerm

typealias Ink = SwiftUI.Color

private extension Int {
    var uiColor: UIColor {
        UIColor(red: CGFloat((self >> 16) & 255) / 255,
                green: CGFloat((self >> 8) & 255) / 255,
                blue: CGFloat(self & 255) / 255, alpha: 1)
    }
    var ink: Ink { Ink(uiColor: uiColor) }
}

struct Theme: Decodable, Identifiable {
    let name: String
    let dark: Bool
    let bg, fg: Int
    let ansi: [Int]
    let cursor, cursorText, selection, selectionText: Int
    let panel, highlight, tint, success, warning: Int
    let author: String?

    var id: String { name }
    var scheme: ColorScheme { dark ? .dark : .light }
    var base: Ink { bg.ink }
    var text: Ink { fg.ink }
    var surface: Ink { panel.ink }
    var selected: Ink { highlight.ink }
    var accent: Ink { tint.ink }
    var positive: Ink { success.ink }
    var caution: Ink { warning.ink }
    var onAccent: Ink { dark ? .black : .white }

    func color(_ index: Int) -> Ink { ansi[index].ink }

    // Keep a functional console if a manually assembled app omits the resource.
    static let catalog: [Theme] = {
        if let url = Bundle.main.url(forResource: "Themes", withExtension: "json"),
           let data = try? Data(contentsOf: url),
           let list = try? JSONDecoder().decode([Theme].self, from: data),
           list.first?.name == "Kaku Dark", list.allSatisfy({ $0.ansi.count == 16 }) {
            return list
        }
        return [Theme(name: "Kaku Dark", dark: true, bg: 0x15141b, fg: 0xd5d4d6,
                      ansi: [0x15141b,0xd85d5d,0x58d8ad,0xdaae76,0x68afda,0xd383da,0x90c9e6,0xd5d4d6,
                             0x9995aa,0xf48787,0x89e7c5,0xf0cd98,0x93cffa,0xbca3fb,0xabe6ee,0xeeeeef],
                      cursor: 0xbca3fb, cursorText: 0x15141b, selection: 0x583f84, selectionText: 0xffffff,
                      panel: 0x1f1d28, highlight: 0x2f2b42, tint: 0xbca3fb, success: 0x58d8ad,
                      warning: 0xdaae76, author: nil)]
    }()
    private static let byName = Dictionary(catalog.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
    static func named(_ name: String) -> Theme { byName[name] ?? catalog[0] }

    func terminal() -> TerminalView {
        let size: CGFloat = UIDevice.current.userInterfaceIdiom == .phone ? 13 : 15
        let font = UIFont(name: "JetBrainsMono-Regular", size: size) ?? .monospacedSystemFont(ofSize: size, weight: .regular)
        let view = TerminalView(frame: .zero, font: font)
        view.inputAccessoryView = nil
        apply(to: view)
        return view
    }

    func apply(to view: TerminalView) {
        // Repaint the existing terminal, including scrollback. Never rebuild
        // the TerminalView, reset the parser or write bytes to the SSH channel.
        view.layer.backgroundColor = bg.uiColor.cgColor
        view.nativeBackgroundColor = bg.uiColor
        view.nativeForegroundColor = fg.uiColor
        view.caretColor = cursor.uiColor
        view.caretTextColor = cursorText.uiColor
        view.selectedTextBackgroundColor = selection.uiColor
        view.selectedTextForegroundColor = selectionText.uiColor
        view.keyboardAppearance = dark ? .dark : .light
        view.indicatorStyle = dark ? .white : .black
        view.installColors(ansi.map {
            SwiftTerm.Color(red8: UInt16($0 >> 16), green8: UInt16(($0 >> 8) & 255), blue8: UInt16($0 & 255))
        })
        view.setNeedsDisplay()
        if view.isFirstResponder { view.reloadInputViews() }
    }
}

struct ThemePreferences: Codable, Equatable {
    var fixed = "Kaku Dark"
    var light = "Kaku Light"
    var dark = "Kaku Dark"
    var followSystem = false
    var favorites: Set<String> = []

    func resolve(_ system: ColorScheme) -> Theme {
        Theme.named(followSystem ? (system == .dark ? dark : light) : fixed)
    }

    mutating func choose(_ theme: Theme) {
        fixed = theme.name
        followSystem = false
        if theme.dark { dark = theme.name } else { light = theme.name }
    }

    private static let key = "appearance.v1"
    static func load() -> ThemePreferences {
        guard let data = UserDefaults.standard.data(forKey: key),
              var prefs = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        prefs.fixed = Theme.named(prefs.fixed).name
        if Theme.named(prefs.light).dark { prefs.light = "Kaku Light" }
        prefs.dark = Theme.named(prefs.dark).dark ? Theme.named(prefs.dark).name : "Kaku Dark"
        prefs.favorites.formIntersection(Theme.catalog.map(\.name))
        return prefs
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.key) }
    }
}

// A fixed SwiftUI preferredColorScheme affects the window. Read the parent
// scene independently so switching to automatic also sees the current OS style.
struct SceneAppearance: UIViewRepresentable {
    let report: (ColorScheme) -> Void

    final class Observer: UIView {
        var report: ((ColorScheme) -> Void)?
        weak var observed: UIWindowScene?
        private var observation: UITraitChangeRegistration?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            let scene = window?.windowScene
            guard observed !== scene else { return }
            if let observation { observed?.unregisterForTraitChanges(observation) }
            observed = scene
            guard let scene else { return }
            observation = scene.registerForTraitChanges([UITraitUserInterfaceStyle.self]) {
                [weak self] (scene: UIWindowScene, _: UITraitCollection) in
                self?.update()
            }
            DispatchQueue.main.async { [weak self] in self?.update() }
        }

        private func update() {
            guard let observed else { return }
            report?(observed.traitCollection.userInterfaceStyle == .dark ? .dark : .light)
        }
    }

    func makeUIView(context: Context) -> Observer {
        let observer = Observer()
        observer.report = report
        observer.isUserInteractionEnabled = false
        return observer
    }
    func updateUIView(_ uiView: Observer, context: Context) {}
}

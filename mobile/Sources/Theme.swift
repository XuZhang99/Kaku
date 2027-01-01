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

    static let defaultDark = "Tokyo Night"
    static let defaultLight = "Tokyo Night Day"

    // A manually assembled app without the JSON resource still has both appearances.
    static let catalog: [Theme] = {
        if let url = Bundle.main.url(forResource: "Themes", withExtension: "json"),
           let data = try? Data(contentsOf: url),
           let list = try? JSONDecoder().decode([Theme].self, from: data),
           list.contains(where: { $0.name == defaultDark && $0.dark }),
           list.contains(where: { $0.name == defaultLight && !$0.dark }),
           list.allSatisfy({ $0.ansi.count == 16 }) {
            return list
        }
        return [
            Theme(name: defaultDark, dark: true, bg: 0x1a1b26, fg: 0xc0caf5,
                  ansi: [0x15161e,0xf7768e,0x9ece6a,0xe0af68,0x7aa2f7,0xbb9af7,0x7dcfff,0xa9b1d6,
                         0x414868,0xf7768e,0x9ece6a,0xe0af68,0x7aa2f7,0xbb9af7,0x7dcfff,0xc0caf5],
                  cursor: 0xc0caf5, cursorText: 0x1a1b26, selection: 0x283457, selectionText: 0xc0caf5,
                  panel: 0x252633, highlight: 0x333545, tint: 0x7aa2f7, success: 0x9ece6a,
                  warning: 0xe0af68, author: "folke"),
            Theme(name: defaultLight, dark: false, bg: 0xe1e2e7, fg: 0x3760bf,
                  ansi: [0xe9e9ed,0xf52a65,0x587539,0x8c6c3e,0x2e7de9,0x9854f1,0x007197,0x6172b0,
                         0xa1a6c5,0xf52a65,0x587539,0x8c6c3e,0x2e7de9,0x9854f1,0x007197,0x3760bf],
                  cursor: 0x3760bf, cursorText: 0xe1e2e7, selection: 0xb6bfe2, selectionText: 0x29488f,
                  panel: 0xd6dae4, highlight: 0xc8cee1, tint: 0x225eaf, success: 0x465e2e,
                  warning: 0x705632, author: "folke")
        ]
    }()
    private static let byName = Dictionary(catalog.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
    static func named(_ name: String) -> Theme { byName[name] ?? byName[defaultDark] ?? catalog[0] }

    func terminal() -> TerminalView {
        let size: CGFloat = UIDevice.current.userInterfaceIdiom == .phone ? 13 : 15
        let font = UIFont(name: "JetBrainsMono-Regular", size: size) ?? .monospacedSystemFont(ofSize: size, weight: .regular)
        let view = KakuTerminal(frame: .zero, font: font)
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
    var fixed = Theme.defaultDark
    var light = Theme.defaultLight
    var dark = Theme.defaultDark
    var followSystem = true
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
    static func load(from defaults: UserDefaults = .standard) -> ThemePreferences {
        guard let data = defaults.data(forKey: key),
              var prefs = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        prefs.fixed = Theme.named(prefs.fixed).name
        if Theme.named(prefs.light).dark { prefs.light = Theme.defaultLight }
        let dark = Theme.named(prefs.dark)
        prefs.dark = dark.dark ? dark.name : Theme.defaultDark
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

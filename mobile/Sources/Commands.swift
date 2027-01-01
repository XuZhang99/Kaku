import SwiftUI
import SwiftTerm

enum TerminalCommand: String, CaseIterable, Identifiable {
    case search = "Find in terminal"
    case newSession = "New SSH session"
    case agents = "Agent tools"
    case activity = "Agent activity"
    case assistant = "Kaku Assistant"
    case generate = "Generate a command"
    case explain = "Explain selection"
    case fix = "Diagnose last failure or output"
    case diff = "Review Git diff"
    case files = "Remote files"
    case upload = "Upload file or image"
    case workspaces = "Workspaces"
    case right = "Split right"
    case below = "Split below"
    case zoom = "Toggle pane zoom"
    case focusPane = "Next pane"
    case network = "Tailscale"
    case themes = "Themes"
    case settings = "Settings"
    case previous = "Previous session"
    case next = "Next session"
    case increase = "Larger text"
    case decrease = "Smaller text"
    case reset = "Reset text size"
    case clear = "Clear scrollback"
    case compose = "Add selection to Agent"
    case close = "Close SSH session"
    case palette = "Command palette"

    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .search: return "magnifyingglass"
        case .newSession: return "plus"
        case .agents, .compose: return "text.bubble"
        case .assistant: return "sparkles"
        case .generate: return "chevron.left.forwardslash.chevron.right"
        case .explain: return "text.quote"
        case .fix: return "wrench.and.screwdriver"
        case .diff: return "arrow.left.arrow.right"
        case .activity: return "waveform"
        case .files: return "folder"
        case .upload: return "arrow.up.doc"
        case .workspaces: return "square.grid.2x2"
        case .right: return SplitAxis.right.symbol
        case .below: return SplitAxis.below.symbol
        case .zoom: return "arrow.up.left.and.arrow.down.right"
        case .focusPane: return "rectangle.2.swap"
        case .network: return "network"
        case .themes: return "paintpalette"
        case .settings: return "gearshape"
        case .previous: return "arrow.left"
        case .next: return "arrow.right"
        case .increase: return "plus.magnifyingglass"
        case .decrease: return "minus.magnifyingglass"
        case .reset: return "textformat.size"
        case .clear: return "eraser"
        case .close: return "xmark"
        case .palette: return "command"
        }
    }
    var shortcut: String? {
        switch self {
        case .right, .below: return "d"
        case .zoom: return "\r"
        case .focusPane: return "`"
        case .assistant: return "l"
        case .files: return "o"
        case .upload: return "u"
        case .search: return "f"
        case .newSession: return "t"
        case .agents, .activity: return "j"
        case .settings: return ","
        case .previous: return "["
        case .next: return "]"
        case .increase: return "="
        case .decrease: return "-"
        case .reset: return "0"
        case .clear: return "k"
        case .close: return "w"
        case .palette: return "p"
        default: return nil
        }
    }
    var shift: Bool { [.palette, .previous, .next, .below, .zoom, .activity].contains(self) }

    func enabled(in app: Workspace) -> Bool {
        switch self {
        case .right, .below: return app.panes.ids.count < PaneTree.maximumPanes
        case .zoom, .focusPane: return app.hasPanes
        case .fix: return app.active != nil && app.active?.assistant.generating == false
        case .explain: return app.selectionActive && !(app.active?.assistant ?? app.localAssistant).generating
        case .files, .upload, .diff: return app.active?.phase == .connected
        case .agents, .close: return app.active != nil
        case .compose: return app.active != nil && app.selectionActive
        case .previous, .next: return !app.sessions.isEmpty
        default: return true
        }
    }

    func perform(in app: Workspace) {
        guard enabled(in: app) else { return }
        if case .palette = app.sheet { app.sheet = nil }
        switch self {
        case .right: app.show(.split(.right))
        case .below: app.show(.split(.below))
        case .zoom: app.toggleZoom(app.focusedID)
        case .focusPane:
            let ids = app.panes.ids
            if let i = ids.firstIndex(of: app.focusedID) { app.focusPane(ids[(i + 1) % ids.count]) }
        case .workspaces: app.show(.spaces)
        case .assistant: app.assistant(tab: app.active)
        case .generate: app.assistant(.command, tab: app.active)
        case .explain: app.assistant(.explain, context: app.terminal.getSelection(), tab: app.active)
        case .fix:
            if let tab = app.active {
                app.assistant(.fix, context: tab.activity.lastFailure ?? tab.terminal.recentOutput(), tab: tab)
            }
        case .diff: if let tab = app.active { app.show(.diff(tab)) }
        case .activity: app.show(.activity)
        case .files: if let tab = app.active { app.show(.files(tab)) }
        case .upload: if let tab = app.active { app.show(.upload(UploadContext(tab: tab))) }
        case .search: app.beginSearch()
        case .newSession: app.show(.ssh(nil))
        case .agents: if let tab = app.active { app.show(.agents(tab)) }
        case .compose: app.composeSelection()
        case .network: app.show(.network)
        case .themes: app.show(.themes)
        case .settings: app.show(.settings)
        case .previous: app.cycle(-1)
        case .next: app.cycle(1)
        case .increase: app.adjustFont(1)
        case .decrease: app.adjustFont(-1)
        case .reset: app.adjustFont(0)
        case .clear: app.terminal.clearScrollback()
        case .close: app.closing = app.active
        case .palette: app.show(.palette)
        }
    }
}

struct CommandPalette: View {
    @EnvironmentObject var app: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    private func includes(_ text: String) -> Bool { query.isEmpty || text.localizedStandardContains(query) }
    var body: some View {
        NavigationStack {
            List {
                Section("Actions") {
                    ForEach(TerminalCommand.allCases.filter { $0 != .palette && $0.enabled(in: app) && includes($0.rawValue) }) { cmd in
                        Button {
                            cmd.perform(in: app)
                        } label: {
                            HStack {
                                Image(systemName: cmd.symbol).foregroundStyle(app.theme.accent).frame(width: 25)
                                Text(cmd.rawValue).foregroundStyle(.primary)
                                Spacer()
                                if let key = cmd.shortcut {
                                    Text((cmd.shift ? "⇧⌘" : "⌘") + (key == "\r" ? "↩" : key.uppercased())).font(.caption.monospaced()).foregroundStyle(.secondary)
                                }
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                            .accessibilityIdentifier("palette.\(cmd.rawValue)")
                    }
                }.listRowBackground(app.theme.surface)
                Section("Sessions") {
                    if includes("Local") {
                        Button("Local", systemImage: "terminal") { app.select(nil); dismiss() }
                    }
                    ForEach(app.sessions.filter { includes($0.title + " " + $0.destination.label) }) { tab in
                        Button(tab.title, systemImage: "rectangle.on.rectangle") { app.select(tab); dismiss() }
                    }
                }.listRowBackground(app.theme.surface)
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Actions or sessions")
            .scrollContentBackground(.hidden).background(app.theme.base)
            .navigationTitle("Commands").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}

// Share one command table between the app and SwiftTerm's input responder.
// Hidden SwiftUI buttons would also appear in VoiceOver's action list.
enum HardwareShortcuts {
    static func commands(in owner: Workspace, action: Selector) -> [UIKeyCommand] {
        var items: [UIKeyCommand] = []
        func register(_ key: String, title: String, shifted: Bool = false) {
            let item = UIKeyCommand(input: key, modifierFlags: shifted ? [.command, .shift] : .command, action: action)
            item.discoverabilityTitle = title
            item.wantsPriorityOverSystemBehavior = true
            items.append(item)
        }
        for command in TerminalCommand.allCases where command.enabled(in: owner) {
            if let key = command.shortcut { register(key, title: command.rawValue, shifted: command.shift) }
        }
        register("+", title: "Larger text")
        for number in 1...9 { register(String(number), title: "Session \(number)") }
        return items
    }

    static func isLocal(_ input: String, modifiers: UIKeyModifierFlags, in owner: Workspace) -> Bool {
        guard modifiers.contains(.command), modifiers.isDisjoint(with: [.alternate, .control]) else { return false }
        let shift = modifiers.contains(.shift)
        let key = input.lowercased()
        if !shift && (["a", "c", "v", "x", "+"].contains(key) || (1...9).contains(Int(key) ?? -1)) {
            return true
        }
        if shift && (key == "+" || key == "=") { return true }
        let base = ["{": "[", "}": "]", "\n": "\r"][key] ?? key
        return TerminalCommand.allCases.contains {
            $0.shortcut == base && $0.shift == shift && $0.enabled(in: owner)
        }
    }

    static func run(_ item: UIKeyCommand, in owner: Workspace) {
        guard owner.sheet == nil, owner.closing == nil, let input = item.input else { return }
        if let number = Int(input), (1...9).contains(number) {
            owner.go(to: number == 9 ? owner.sessions.count : number - 1)
        } else if input == "+" { owner.adjustFont(1) }
        else if let action = TerminalCommand.allCases.first(where: {
            $0.shortcut == input.lowercased() && $0.shift == item.modifierFlags.contains(.shift)
        }) { action.perform(in: owner) }
    }
}

// Keep Command shortcuts available with the terminal keyboard dismissed.
// This responder has no text input of its own and yields to the active pane.
struct ShortcutReceiver: UIViewRepresentable {
    let owner: Workspace
    let enabled: Bool

    final class Receiver: UIView {
        weak var owner: Workspace?
        var enabled = false
        override var canBecomeFirstResponder: Bool {
            guard let owner else { return false }
            return enabled && window != nil && owner.sheet == nil && owner.closing == nil &&
                !owner.searching && !owner.terminal.isFirstResponder
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            refresh()
        }

        func refresh() {
            DispatchQueue.main.async { [weak self] in
                guard let self, !isFirstResponder, canBecomeFirstResponder else { return }
                _ = becomeFirstResponder()
            }
        }

        override var keyCommands: [UIKeyCommand]? {
            guard canBecomeFirstResponder, let owner else { return nil }
            return HardwareShortcuts.commands(in: owner, action: #selector(runAppShortcut(_:)))
        }

        @objc private func runAppShortcut(_ item: UIKeyCommand) {
            if canBecomeFirstResponder, let owner { HardwareShortcuts.run(item, in: owner) }
        }
    }

    func makeUIView(context: Context) -> Receiver {
        let receiver = Receiver()
        receiver.owner = owner
        owner.shortcutReceiver = receiver
        return receiver
    }

    func updateUIView(_ view: Receiver, context: Context) {
        view.enabled = enabled
        if enabled && !view.isFirstResponder { view.refresh() }
        if !enabled && view.isFirstResponder { _ = view.resignFirstResponder() }
    }
}

import SwiftUI
import SwiftTerm

struct TerminalPreferences: Codable, Equatable {
    enum FontFace: String, Codable, CaseIterable {
        case jetBrains = "JetBrains Mono", system = "System Mono", menlo = "Menlo", courier = "Courier"
        func font(_ size: Int) -> UIFont {
            let name: String
            switch self {
            case .jetBrains: name = "JetBrainsMono-Regular"
            case .system: name = ""
            case .menlo: name = "Menlo-Regular"
            case .courier: name = "Courier"
            }
            return UIFont(name: name, size: CGFloat(size)) ?? .monospacedSystemFont(ofSize: CGFloat(size), weight: .regular)
        }
    }

    enum KeyLayout: String, Codable, CaseIterable {
        case shell = "Shell", vim = "Vim", tmux = "tmux", agents = "Agents", custom = "Custom"
        var keys: [String] {
            switch self {
            case .shell: return ["Esc", "Tab", "Ctrl", "^C", "^D", "↑", "↓", "←", "→", "/", "-", "|", "~"]
            case .vim: return ["Esc", ":", "/", "Ctrl", "^R", "←", "↓", "↑", "→", "Tab", "$", "^", "%"]
            case .tmux: return ["^B", "Esc", "[", "]", "%", "\"", "c", "n", "p", "z", "↑", "↓", "←", "→", "Ctrl"]
            case .agents: return ["Esc", "^C", "^D", "↑", "↓", "⇧Tab", "Tab", "Ctrl", "/", "@", "←", "→", "-", "|", "~"]
            case .custom: return []
            }
        }
    }

    struct Snippet: Identifiable, Codable, Equatable {
        var id = UUID().uuidString
        var label: String
        var text: String
    }

    static var standardSize: Int { UIDevice.current.userInterfaceIdiom == .phone ? 13 : 15 }
    static let availableKeys = ["Esc","Ctrl","Tab","⇧Tab","^C","^B","^D","^L","^R","^Z","^A","^E","^U","^W",
                                "↑","↓","←","→","Home","End","PgUp","PgDn","/","-","|","~","@",":","_","$",
                                "%","\"","'","\\","[","]","{","}","(","&",")","*","#","=",";"]
    var face: FontFace = .jetBrains
    var fontSize = standardSize
    var spacing = 100
    var cursor = "blinkBlock"
    var scrollback = 5000
    var pinch = true
    var swipe = true
    var copySelection = false
    var openLinks = true
    var allowMouse = true
    var layout = KeyLayout.agents
    var custom = KeyLayout.shell.keys
    var snippets: [Snippet] = []
    var retries = 4
    var haptics = true

    static func load() -> Self {
        guard let data = UserDefaults.standard.data(forKey: "terminal.v1"),
              let settings = try? JSONDecoder().decode(Self.self, from: data),
              (9...32).contains(settings.fontSize), (100...180).contains(settings.spacing),
              (100...50000).contains(settings.scrollback), (0...6).contains(settings.retries)
        else { return Self() }
        return settings
    }

    func persist() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: "terminal.v1") }
    }

    func apply(_ view: TerminalView, previous: Self? = nil) {
        if previous?.face != face || previous?.fontSize != fontSize { view.font = face.font(fontSize) }
        if previous?.spacing != spacing { view.lineSpacing = CGFloat(spacing) / 100 }
        if previous?.scrollback != scrollback { view.changeScrollback(scrollback) }
        if previous?.cursor != cursor { view.getTerminal().setCursorStyle(CursorStyle(tagName: cursor) ?? .blinkBlock) }
        view.allowMouseReporting = allowMouse
        view.linkReporting = openLinks ? .implicit : .none
    }

    static func bytes(for key: String, applicationCursor: Bool) -> [UInt8] {
        let sequences = ["Esc":"\u{1b}", "Tab":"\t", "⇧Tab":"\u{1b}[Z", "PgUp":"\u{1b}[5~", "PgDn":"\u{1b}[6~"]
        let arrows = ["↑":"A","↓":"B","←":"D","→":"C","Home":"H","End":"F"]
        if let suffix = arrows[key] { return Array(((applicationCursor ? "\u{1b}O" : "\u{1b}[") + suffix).utf8) }
        if key.count == 2, key.first == "^", let byte = key.utf8.last { return [byte & 31] }
        return Array((sequences[key] ?? key).utf8)
    }
}

struct SettingsPanel: View {
    @EnvironmentObject private var app: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var confirmReset = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Appearance") {
                    Button { app.sheet = .themes } label: {
                        HStack {
                            Label("Themes", setting: .themes)
                            Spacer()
                            Text(app.theme.name).foregroundStyle(.secondary).lineLimit(1)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    AppIconLink()
                    NavigationLink { DisplayPreferences() } label: { Label("Font & cursor", setting: .fontSize) }
                }.listRowBackground(app.theme.surface)
                Section("Terminal") {
                    Picker(selection: $app.settings.scrollback) {
                        ForEach([500, 1000, 5000, 10000, 20000, 50000], id: \.self) { Text("\($0.formatted()) lines").tag($0) }
                    } label: { Label("Scrollback", setting: .scrollback) }
                    // Rebuild the menu’s cached tint when the appearance changes.
                    .id(app.theme.name)
                    Toggle(isOn: $app.settings.openLinks) {
                        Label("Open links & paths", setting: .link)
                    }
                    Toggle(isOn: $app.settings.copySelection) {
                        Label("Copy on selection", setting: .copy)
                    }
                    Toggle(isOn: $app.settings.allowMouse) {
                        Label("Mouse reporting to apps", setting: .mouse)
                    }
                }.listRowBackground(app.theme.surface)
                Section("Keyboard & gestures") {
                    NavigationLink { KeyPreferences() } label: {
                        HStack {
                            Label("Shortcut bar", setting: .keyboard)
                            Spacer()
                            Text(app.settings.layout.rawValue).foregroundStyle(.secondary)
                        }
                    }
                    Toggle(isOn: $app.settings.pinch) {
                        Label("Pinch to resize text", setting: .pinch)
                    }
                    Toggle(isOn: $app.settings.swipe) {
                        Label("Two-finger swipe to switch", setting: .swipe)
                    }
                    Toggle(isOn: $app.settings.haptics) {
                        Label("Haptic feedback", setting: .haptics)
                    }
                }.listRowBackground(app.theme.surface)
                ActivityPreferences()
                Section {
                    NavigationLink { SSHPreferences() } label: { Label("SSH & tmux", setting: .ssh) }
                    Button { app.sheet = .network } label: {
                        HStack {
                            Label {
                                Text("Tailscale")
                            } icon: {
                                TailnetStatusIcon().frame(width: 24)
                            }
                            Spacer()
                            Text(app.status).foregroundStyle(.secondary)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    Toggle(isOn: $app.autoConnectTailscale) {
                        Label("Auto-connect Tailscale", setting: .autoConnect)
                    }.accessibilityIdentifier("settings.autoConnectTailscale")
                } header: {
                    Text("Connections")
                } footer: {
                    Text("Reconnect to Tailscale when Kaku launches after you’ve signed in. Turning this off keeps the current connection open.")
                }.listRowBackground(app.theme.surface)
                Section {
                    Button(role: .destructive) { confirmReset = true } label: {
                        Label("Reset terminal settings", setting: .reset)
                    }.tint(.red)
                } footer: {
                    Text("Kaku Mobile \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")")
                }.listRowBackground(app.theme.surface)
            }
            .scrollContentBackground(.hidden).background(app.theme.base)
            .navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .confirmationDialog("Reset display, input, shortcuts and reconnect settings?", isPresented: $confirmReset, titleVisibility: .visible) {
                Button("Reset", role: .destructive) { app.settings = TerminalPreferences() }
            }
        }
        .tint(app.theme.accent)
        .preferredColorScheme(app.theme.scheme)
    }
}

private struct DisplayPreferences: View {
    @EnvironmentObject var app: Workspace
    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text("~/project  ❯  git status").foregroundStyle(app.theme.accent)
                    Text("On branch main")
                    Text("0O  1lI  {}  ->  中文").foregroundStyle(app.theme.positive)
                }
                .lineSpacing(CGFloat(app.settings.spacing - 100) * CGFloat(app.settings.fontSize) / 100)
                .font(Font(app.settings.face.font(app.settings.fontSize)))
                .padding(.vertical, 8).foregroundStyle(app.theme.text)
            }.listRowBackground(app.theme.base)
            Section {
                Picker(selection: $app.settings.face) {
                    ForEach(TerminalPreferences.FontFace.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                } label: { Label("Font", setting: .font) }
                .id(app.theme.name)
                Stepper(value: $app.settings.fontSize, in: 9...32) {
                    Label("Size  \(app.settings.fontSize) pt", setting: .fontSize)
                }
                Stepper(value: $app.settings.spacing, in: 100...180, step: 5) {
                    Label("Line spacing  \(app.settings.spacing)%", setting: .spacing)
                }
                Picker(selection: $app.settings.cursor) {
                    ForEach(CursorStyle.allCases, id: \.tagName) { Text($0.displayName).tag($0.tagName) }
                } label: { Label("Cursor", setting: .cursor) }
                .id(app.theme.name)
                Button { app.adjustFont(0) } label: { Label("Reset text size", setting: .reset) }
            }.listRowBackground(app.theme.surface)
        }
        .scrollContentBackground(.hidden).background(app.theme.base)
        .navigationTitle("Font & cursor")
    }
}

private struct KeyPreferences: View {
    @EnvironmentObject var app: Workspace
    @State private var keyLabel = ""
    @State private var snippet = ""
    @State private var editMode = EditMode.inactive

    var body: some View {
        Form {
            Section {
                Picker(selection: $app.settings.layout) {
                    ForEach(TerminalPreferences.KeyLayout.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                } label: { Label("Layout", setting: .layout) }
                .id(app.theme.name)
                if app.settings.layout != .custom {
                    Label(app.settings.layout.keys.joined(separator: "  "), setting: .keyboard)
                        .font(.system(.footnote, design: .monospaced))
                    Button {
                        app.settings.custom = app.settings.layout.keys
                        app.settings.layout = .custom
                    } label: { Label("Customize this layout", setting: .customize) }
                }
            }.listRowBackground(app.theme.surface)
            if app.settings.layout == .custom {
                Section {
                    ForEach(app.settings.custom, id: \.self) { key in Label(key, setting: .keyboard).monospaced() }
                        .onMove { app.settings.custom.move(fromOffsets: $0, toOffset: $1) }
                        .onDelete { app.settings.custom.remove(atOffsets: $0) }
                    Menu {
                        ForEach(TerminalPreferences.availableKeys.filter { !app.settings.custom.contains($0) }, id: \.self) { key in
                            Button(key, systemImage: "keyboard") { app.settings.custom.append(key) }
                        }
                    } label: { Label("Add key", setting: .add) }
                } header: {
                    HStack { Text("Keys"); Spacer(); EditButton() }
                }.listRowBackground(app.theme.surface)
            }
            Section {
                ForEach(app.settings.snippets) { item in
                    LabeledContent {
                        Text(item.text)
                    } label: { Label(item.label, setting: .snippet) }
                    .lineLimit(2)
                }.onDelete { app.settings.snippets.remove(atOffsets: $0) }
                Label { TextField("Button label", text: $keyLabel) } icon: { SettingsIcon.label }
                Label { TextField("Text to insert", text: $snippet) } icon: { SettingsIcon.text }
                Button {
                    app.settings.snippets.append(.init(label: keyLabel, text: snippet))
                    keyLabel = ""
                    snippet = ""
                } label: { Label("Add snippet", setting: .add) }
                .disabled(keyLabel.trimmingCharacters(in: .whitespaces).isEmpty || keyLabel.count > 16 ||
                          AgentInput.encode(snippet, bracketed: false) == nil || snippet.count > 512)
            } header: { Text("Text shortcuts") } footer: {
                Text("These insert text without Return. They are saved in preferences, so keep secrets out of them.")
            }.listRowBackground(app.theme.surface)
        }
        .environment(\.editMode, $editMode)
        .textInputAutocapitalization(.never).autocorrectionDisabled()
        .scrollContentBackground(.hidden).background(app.theme.base)
        .navigationTitle("Shortcut bar")
    }
}

private struct SSHPreferences: View {
    @EnvironmentObject var app: Workspace
    @State private var names = KeyStore.names()
    @State private var remove: String?
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                Stepper(value: $app.settings.retries, in: 0...6) {
                    Label("Auto retries   \(app.settings.retries)", setting: .retries)
                }
            } header: { Text("tmux recovery") } footer: {
                Text("Unplanned drops only. Set to zero for manual reconnect.")
            }.listRowBackground(app.theme.surface)
            Section("Keychain") {
                if names.isEmpty { Label("No saved keys", setting: .ssh).foregroundStyle(.secondary) }
                ForEach(names, id: \.self) { name in
                    Button { remove = name } label: { Label(name, setting: .ssh) }
                }
                if let error {
                    Label(error, setting: .warning).foregroundStyle(app.theme.caution).tint(app.theme.caution)
                }
            }.listRowBackground(app.theme.surface)
            Section {
                if app.saved.isEmpty { Label("No saved servers", setting: .server).foregroundStyle(.secondary) }
                ForEach(app.saved) { item in
                    VStack(alignment: .leading, spacing: 8) {
                        ServerLabel(server: item)
                        Text(item.pin).font(.caption.monospaced()).textSelection(.enabled)
                    }
                    .swipeActions(allowsFullSwipe: false) {
                        Button("Forget", role: .destructive) { app.forget(item) }
                    }
                }
            } header: { Text("Saved servers") } footer: {
                Text("Swipe left to forget a server and its fingerprint. Open sessions, workspaces and Keychain items are kept.")
            }.listRowBackground(app.theme.surface)
        }
        .confirmationDialog("Delete this key from Keychain?", isPresented: Binding(get: { remove != nil }, set: { if !$0 { remove = nil } }), titleVisibility: .visible, presenting: remove) { name in
            Button("Delete " + name, role: .destructive) {
                do { try KeyStore.delete(name); names = KeyStore.names() }
                catch { self.error = error.localizedDescription }
            }
        }
        .scrollContentBackground(.hidden).background(app.theme.base)
        .navigationTitle("SSH & tmux")
    }
}

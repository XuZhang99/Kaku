import SwiftUI

enum ShellPath {
    static func quote(_ path: String) -> String {
        "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
    static func expandable(_ path: String) -> String {
        if path == "~" { return "\"$HOME\"" }
        if path.hasPrefix("~/") { return "\"$HOME\"/" + quote(String(path.dropFirst(2))) }
        return quote(path)
    }
}

struct SessionProject: Codable, Equatable {
    var folder = ""
    var command = ""
    var valid: Bool {
        [folder, command].allSatisfy {
            $0.isEmpty || ($0.utf8.count <= 2048 && AgentInput.encode($0, bracketed: false) != nil)
        }
    }
    var changeDirectory: String { "cd -- " + ShellPath.expandable(folder) }
}

struct SavedSpace: Codable, Identifiable {
    struct Member: Codable, Identifiable {
        var id: String
        var label: String
        var destination: Destination
        var project: SessionProject
        var agent: AgentInput
        var keyAlias: String?
        var quickLogin: Bool
    }

    var id = UUID().uuidString
    var name: String
    var members: [Member]
    var panes: PaneTree
    var focus: String
    var maximized: Bool

    var isValid: Bool {
        let ids = Set(members.map(\.id))
        return !name.isEmpty && panes.valid && panes.ids.contains(focus) && members.count == ids.count &&
            panes.ids.allSatisfy { $0 == PaneTree.localID || ids.contains($0) } &&
            members.allSatisfy { member in
                let d = member.destination
                return UUID(uuidString: member.id) != nil && !d.pin.isEmpty && !d.host.isEmpty &&
                    (1...65535).contains(d.port) && (d.peer == nil || d.peer?.ip == d.host) &&
                    (d.tmux.isEmpty || Destination.valid(d.tmux)) && member.project.valid
            }
    }

    private static var file: URL { URL.applicationSupportDirectory.appending(path: "spaces-v1.json") }
    static func load() -> [SavedSpace] {
        guard let data = try? Data(contentsOf: file),
              let spaces = try? JSONDecoder().decode([SavedSpace].self, from: data) else { return [] }
        return spaces.filter(\.isValid)
    }
    static func save(_ spaces: [SavedSpace]) throws {
        try FileManager.default.createDirectory(at: URL.applicationSupportDirectory, withIntermediateDirectories: true)
        try JSONEncoder().encode(spaces).write(to: file, options: [.atomic, .completeFileProtection])
    }
}

extension Workspace {
    func snapshot(_ name: String, includeHidden: Bool) -> SavedSpace {
        let items = sessions.filter { includeHidden || panes.ids.contains($0.id) }.map {
            SavedSpace.Member(id: $0.id, label: $0.name, destination: $0.destination,
                              project: $0.project, agent: $0.agent, keyAlias: $0.keyAlias, quickLogin: $0.quickLogin)
        }
        return SavedSpace(name: String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60)),
                          members: items, panes: panes, focus: focusedID, maximized: maximized)
    }

    func updateSpaces(_ spaces: [SavedSpace]) throws {
        try SavedSpace.save(spaces)
        self.spaces = spaces
    }

    // Opening a workspace never closes unrelated tabs or types commands.
    // Only an explicit restore can sign in with a saved, passwordless identity.
    func restore(_ space: SavedSpace, signIn: Bool) {
        guard space.isValid else { return }
        var mapping = [String: String]()
        let candidates = sessions
        for member in space.members {
            let d = member.destination
            let matches = candidates.filter {
                !mapping.values.contains($0.id) && $0.destination.sameTarget(as: d) && $0.destination.pin == d.pin
            }
            let match = matches.first(where: { $0.id == member.id || $0.restoredID == member.id }) ??
                (d.tmux.isEmpty ? nil : matches.first)
            let tab = match ?? addTab(d)
            mapping[member.id] = tab.id
            tab.restoredID = member.id
            tab.name = member.label
            tab.agent = member.agent
            tab.project = member.project
            if match == nil {
                tab.keyAlias = member.keyAlias
                tab.quickLogin = member.quickLogin
                tab.phase = .locked
                tab.message = "Sign in to restore " + d.label
            }
            guard signIn, tab.phase == .locked || tab.phase == .closed else { continue }
            if let peer = d.peer, !peers.contains(where: { $0.ip == peer.ip }) {
                tab.message = "Start Tailscale and select Sign in to restore this session."
                continue
            }
            if tab.hasLogin { reconnect(tab) }
            else if member.quickLogin {
                if let alias = member.keyAlias {
                    guard let key = try? KeyStore.fetch(alias) else {
                        tab.message = "Saved key unavailable. Choose a key to sign in."
                        continue
                    }
                    authenticate(tab, key: key, keyAlias: alias, attach: !d.tmux.isEmpty)
                } else { authenticate(tab, attach: !d.tmux.isEmpty) }
            }
        }
        sheet = nil
        panes = space.panes.remap(mapping)
        maximized = space.maximized
        focusPane(mapping[space.focus] ?? PaneTree.localID)
    }
}

struct WorkspacePanel: View {
    @EnvironmentObject private var app: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var includeHidden = false
    @State private var signIn = false
    @State private var remove: SavedSpace?
    @State private var replace: SavedSpace?
    @State private var error = false

    private var current: SavedSpace { app.snapshot(name, includeHidden: includeHidden) }

    private func save(_ list: [SavedSpace]) {
        do {
            try app.updateSpaces(list)
            name = ""
        } catch { self.error = true }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("Name this workspace", text: $name)
                    Toggle("Include hidden SSH tabs", isOn: $includeHidden)
                    Button("Save current layout", systemImage: "square.and.arrow.down") {
                        if let old = app.spaces.first(where: { $0.name == current.name }) { replace = old }
                        else { save([current] + app.spaces) }
                    }.disabled(!current.isValid)
                } header: { Text("Current layout · \(app.panes.ids.count) panes") } footer: {
                    if current.members.contains(where: { $0.destination.pin.isEmpty }) {
                        Text("Finish signing in to all included hosts before saving.")
                    } else {
                        Text("Saves layout, labels, SSH destinations, host fingerprints, Keychain names and project shortcuts on this device. Passwords, key data, terminal output and drafts stay out of the workspace.")
                    }
                }.listRowBackground(app.theme.surface)
                if !app.spaces.isEmpty {
                    Section {
                        Toggle("Connect when opening", isOn: $signIn)
                    } footer: {
                        Text("Uses a verified host and a saved key without a passphrase, a passwordless login or an open tab’s cached login. Start Tailscale first for private devices. Other tabs will ask you to sign in.")
                    }.listRowBackground(app.theme.surface)
                    Section("Open workspace") {
                        ForEach(app.spaces) { space in
                            Button { app.restore(space, signIn: signIn) } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    Label(space.name, systemImage: "square.grid.2x2").font(.headline)
                                    Text("\(space.panes.ids.count) panes · \(space.members.count) SSH sessions")
                                    ForEach(space.members) { item in
                                        Text(item.destination.label + (item.destination.tmux.isEmpty ? "" : " · " + item.destination.tmux))
                                            .lineLimit(1).truncationMode(.middle)
                                    }
                                }.font(.caption).padding(.vertical, 4)
                            }.swipeActions {
                                Button("Delete", role: .destructive) { remove = space }
                            }
                        }
                    }.listRowBackground(app.theme.surface)
                }
                Section("Add pane") {
                    ForEach(SplitAxis.allCases, id: \.self) { axis in
                        Button(axis.rawValue, systemImage: axis.symbol) { app.show(.split(axis)) }
                    }
                }.disabled(app.panes.ids.count >= PaneTree.maximumPanes).listRowBackground(app.theme.surface)
            }
            .navigationTitle("Workspaces").navigationBarTitleDisplayMode(.inline)
            .scrollContentBackground(.hidden).background(app.theme.base)
            .toolbar { Button("Done") { dismiss() } }
            .alert("Cannot save workspaces", isPresented: $error) { Button("OK") {} }
            .confirmationDialog("Delete this saved workspace?", isPresented: Binding(get: { remove != nil }, set: { if !$0 { remove = nil } }),
                                titleVisibility: .visible, presenting: remove) { old in
                Button("Delete " + old.name, role: .destructive) { save(app.spaces.filter { $0.id != old.id }) }
            }
            .confirmationDialog("Replace this saved workspace?", isPresented: Binding(get: { replace != nil }, set: { if !$0 { replace = nil } }),
                                titleVisibility: .visible, presenting: replace) { old in
                Button("Replace " + old.name, role: .destructive) { save([current] + app.spaces.filter { $0.id != old.id }) }
            }
        }
    }
}

struct ProjectPanel: View {
    @EnvironmentObject private var app: Workspace
    @Environment(\.dismiss) private var dismiss
    @Bindable var tab: RemoteTab
    var body: some View {
        NavigationStack {
            Form {
                Section("Project directory") {
                    TextField("/home/user/project", text: $tab.project.folder)
                    if !tab.project.folder.isEmpty { insertButton(tab.project.changeDirectory) }
                }.listRowBackground(app.theme.surface)
                Section {
                    TextField("Command to insert", text: $tab.project.command)
                    if !tab.project.command.isEmpty { insertButton(tab.project.command) }
                } header: { Text("Startup shortcut") } footer: {
                    Text("Tap a shortcut to insert it at the current prompt. Press Return yourself. To keep these fields after closing the tab, save a workspace. Don't put secrets here.")
                }.listRowBackground(app.theme.surface)
                if !tab.project.valid {
                    Text("Use at most 2 KB per field, without control characters.").foregroundStyle(app.theme.caution)
                }
            }
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            .navigationTitle("Project shortcuts").navigationBarTitleDisplayMode(.inline)
            .scrollContentBackground(.hidden).background(app.theme.base)
            .toolbar { Button("Done") { dismiss() }.disabled(!tab.project.valid) }
        }
    }

    private func insertButton(_ text: String) -> some View {
        Button {
            app.select(tab)
            if app.insert(text, into: tab) { dismiss() }
        } label: { Label("Insert " + text, systemImage: "text.insert").font(.footnote.monospaced()) }
        .disabled(!tab.project.valid || tab.phase != .connected)
    }
}

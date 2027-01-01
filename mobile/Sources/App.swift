import SwiftUI

@main
struct KakuMobile: App {
    @StateObject private var app = Workspace()

    var body: some Scene {
        WindowGroup {
            TerminalHome()
                .environmentObject(app)
                .preferredColorScheme(app.appearance.followSystem ? nil : app.theme.scheme)
                .tint(app.theme.accent)
        }
    }
}

struct TailnetMark: View {
    var body: some View {
        Grid(horizontalSpacing: 3, verticalSpacing: 3) {
            ForEach(0..<3) { y in
                GridRow {
                    ForEach(0..<3) { x in
                        Circle().frame(width: 5, height: 5)
                            .opacity(y == 1 || (x == 1 && y == 0) ? 1 : 0.32)
                    }
                }
            }
        }.accessibilityHidden(true)
    }
}

struct TailnetStatusIcon: View {
    @EnvironmentObject private var app: Workspace

    var body: some View {
        let connected = app.status == "Running"
        return TailnetMark()
            .foregroundStyle(connected ? app.theme.positive : app.theme.accent)
            .overlay(alignment: .bottomTrailing) {
                if connected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(app.theme.positive)
                        .background(Circle().fill(app.theme.surface).padding(-1))
                        .offset(x: 4, y: 4)
                }
            }
            .accessibilityHidden(true)
    }
}

struct TerminalHome: View {
    @EnvironmentObject var app: Workspace
    @Environment(\.scenePhase) private var scenePhase
    @State private var showSidebar = true
    @State private var renaming: RemoteTab?
    @State private var newName = ""

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width > 740 && geo.size.height > 520
            HStack(spacing: 0) {
                if wide && showSidebar { sidebar.frame(width: 230) }
                VStack(spacing: 0) {
                    header(wide: wide)
                    Divider()
                    if app.searching { FindBar() }
                    if let tab = app.active, tab.phase != .connected { connectionStatus(tab) }
                    PaneView()
                    Divider()
                    TerminalInputBar()
                }
            }.background(app.theme.base.ignoresSafeArea())
        }
        .background(ShortcutReceiver(owner: app, enabled: scenePhase == .active && !app.searching && app.sheet == nil &&
                                      app.closing == nil && renaming == nil && app.serverError == nil))
        .sheet(item: $app.sheet, onDismiss: app.resumeSnippetKeyboard) { screen in
            switch screen {
            case .files(let tab, let path): FileBrowser(tab: tab, initialPath: path)
            case .preview(let tab, let item): FileEditor(tab: tab, item: item)
            case .upload(let context): UploadPanel(context: context)
            case .diff(let tab): GitDiff(tab: tab)
            case .activity: ActivityPanel()
            case .snippets:
                NavigationStack { SnippetLibrary(inserting: true) }
                    .tint(app.theme.accent).preferredColorScheme(app.theme.scheme)
            case .saveSelection(let text): SnippetEditor(CodeSnippet(text: text))
            case .spaces: WorkspacePanel()
            case .split(let axis): SplitPicker(axis: axis)
            case .project(let tab): ProjectPanel(tab: tab)
            // Changing targets in an already presented sheet must recreate
            // the form, including its private key, password and passphrase.
            case .authenticate(let tab):
                SSHForm(peer: tab.destination.peer, previous: tab.destination, login: tab).id(screen.id)
            case .splitSSH(let axis, let peer, let saved):
                SSHForm(peer: peer, previous: saved, splitAxis: axis).id(screen.id)
            case .network: NetworkPanel()
            case .servers:
                NavigationStack {
                    ServerList().toolbar { Button("Done") { app.sheet = nil } }
                }
            case .themes: ThemePanel()
            case .palette: CommandPalette()
            case .settings: SettingsPanel()
            case .reference(let item): ReferencePanel(item: item)
            case .ssh(let peer, let destination):
                SSHForm(peer: peer, previous: destination).id(screen.id)
            case .agents(let tab): AgentPanel(tab: tab)
            }
        }
        .alert("Could not update saved servers", isPresented: Binding(
            get: { app.serverError != nil }, set: { if !$0 { app.serverError = nil } }
        )) {
            Button("OK") {}
        } message: { Text(app.serverError ?? "") }
        .alert("Rename session", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }),
               presenting: renaming) { tab in
            TextField("Session label", text: $newName)
            Button("Save") { tab.name = String(newName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60)) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("Changes the label in Kaku only.") }
        .confirmationDialog("Close this SSH session?", isPresented: Binding(get: { app.closing != nil }, set: { if !$0 { app.closing = nil } }),
                            titleVisibility: .visible, presenting: app.closing) { tab in
            Button("Close " + tab.title, role: .destructive) { app.close(tab) }
        } message: { tab in
            Text(tab.destination.tmux.isEmpty ? "The remote shell will disconnect." : "The remote tmux session can be reattached later.")
        }
        .background(SceneAppearance(report: app.systemChanged))
        .onChange(of: scenePhase) { _, phase in app.foregroundChanged(phase == .active) }
        .overlay { if scenePhase != .active { app.theme.base.ignoresSafeArea().overlay(Image(systemName: "terminal").font(.largeTitle)) } }
    }

    private func connectionStatus(_ tab: RemoteTab) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if tab.phase == .verify {
                Text("Verify SSH host").font(.headline)
                Text("Check the fingerprint for \(tab.destination.host) on port \(tab.destination.port) with the server owner.")
                    .font(.subheadline)
                Text(tab.fingerprint).font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
                HStack {
                    Button("Cancel", role: .cancel) { app.verify(tab, allow: false) }
                    Spacer()
                    Button(tab.remember ? "Trust & remember" : "Trust this session") { app.verify(tab, allow: true) }.buttonStyle(.borderedProminent).foregroundStyle(app.theme.onAccent)
                }
            } else if tab.phase == .closed || tab.phase == .waiting || tab.phase == .locked {
                Text(tab.message).font(.subheadline)
                HStack {
                    if tab.phase == .waiting { Text("Retry \(tab.failures + 1) of \(app.settings.retries)").font(.caption).foregroundStyle(.secondary) }
                    Spacer()
                    Button(tab.hasLogin ? "Reconnect" : tab.destination.pin.isEmpty ? "Edit connection" : "Sign in") { app.reconnect(tab) }.buttonStyle(.bordered)
                }
            } else {
                HStack { ProgressView(); Text(tab.phase.rawValue).font(.subheadline) }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding().background(app.theme.surface)
    }

    @ViewBuilder private func actions(_ tab: RemoteTab) -> some View {
        if tab.phase == .connected {
            Button("Git diff", systemImage: "arrow.left.arrow.right") { app.select(tab); app.show(.diff(tab)) }
            Button("Remote files", systemImage: "folder") { app.select(tab); app.show(.files(tab)) }
            Button("Upload", systemImage: "arrow.up.doc") { app.select(tab); app.show(.upload(UploadContext(tab: tab))) }
        }
        Button("Project shortcuts", systemImage: "folder.badge.gearshape") { app.show(.project(tab)) }
        if tab.hasLogin && tab.phase == .closed {
            Button("Sign in again", systemImage: "key") { app.show(.authenticate(tab)) }
        }
        Button("Rename", systemImage: "pencil") { newName = tab.title; renaming = tab }
        Button("Close session", systemImage: "xmark", role: .destructive) { app.closing = tab }
    }

    private func header(wide: Bool) -> some View {
        HStack(spacing: 0) {
            if wide {
                Button { showSidebar.toggle() } label: {
                    Image(systemName: "sidebar.left").frame(width: 46, height: 46)
                }.accessibilityLabel("Toggle sidebar")
            }
            Menu {
                Section("Sessions") {
                    Button("Local", systemImage: app.active == nil ? "checkmark" : "terminal") { app.select(nil) }
                    ForEach(Array(app.sessions.enumerated()), id: \.element.id) { index, tab in
                        Button { app.select(tab) } label: {
                            Label("\(index + 1)  \(tab.title)", systemImage: tab === app.active ? "checkmark" : "desktopcomputer")
                            Text(tab.destination.label + " · " + tab.phase.rawValue)
                        }
                    }
                }
                if !app.saved.isEmpty {
                    Button("Saved servers", systemImage: "server.rack") { app.show(.servers) }
                }
                Section("Layout") {
                    Button("Workspaces", systemImage: "square.grid.2x2") { app.show(.spaces) }
                    ForEach(SplitAxis.allCases, id: \.self) { axis in
                        Button(axis.rawValue, systemImage: axis.symbol) { app.show(.split(axis)) }
                            .disabled(app.panes.ids.count >= PaneTree.maximumPanes)
                    }
                    if app.hasPanes {
                        Button(app.maximized ? "Restore panes" : "Maximize pane", systemImage: "arrow.up.left.and.arrow.down.right") {
                            app.maximized.toggle()
                        }
                        Button("Single pane", systemImage: "rectangle") {
                            app.panes = .leaf(app.focusedID)
                            app.maximized = false
                        }
                    }
                }
                if let tab = app.active { Section { actions(tab) } }
                Section {
                    Button("Agent activity", systemImage: "waveform") { app.show(.activity) }
                    Button("Find", systemImage: "magnifyingglass") { app.beginSearch() }
                    Button("Settings", systemImage: "gearshape") { app.show(.settings) }
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: app.active == nil ? "terminal" : "rectangle.on.rectangle")
                        .foregroundStyle(app.theme.accent)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(app.active?.title ?? "Local").font(.system(.subheadline, design: .monospaced).weight(.semibold))
                        if let tab = app.active {
                            Text(tab.activity.report?.label ?? ((tab.title == tab.destination.label ? "SSH · " + String(tab.destination.port) : tab.destination.label) + (tab.destination.tmux.isEmpty ? "" : " · tmux")))
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }.lineLimit(1).truncationMode(.middle)
                    Image(systemName: "chevron.down").font(.caption2.bold()).foregroundStyle(.secondary)
                }.padding(.leading, wide ? 6 : 16).frame(height: 50)
            }.accessibilityLabel("Switch sessions")
            Spacer(minLength: 6)
            ActivityButton()
            Button { app.show(.palette) } label: {
                Image(systemName: "command").frame(width: 42, height: 46)
            }.accessibilityLabel("Command palette")
            Button {
                _ = app.terminal.resignFirstResponder()
                app.sheet = .themes
            } label: {
                Image(systemName: "paintpalette").foregroundStyle(app.theme.accent).frame(width: 44, height: 46)
            }.accessibilityLabel("Themes")
            Button { app.show(.network) } label: {
                TailnetStatusIcon().frame(width: 44, height: 46).contentShape(Rectangle())
            }
            .accessibilityLabel("Tailscale")
            .accessibilityValue(networkAccessibilityValue)
            .accessibilityIdentifier("header.tailscale")
            Button { app.sheet = .ssh(nil) } label: {
                Image(systemName: "plus").frame(width: 44, height: 46)
            }.accessibilityLabel("New SSH connection")
        }
        .padding(.trailing, 4).foregroundStyle(.primary).background(app.theme.surface)
    }

    private var sidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 9) {
                Label("Kaku", systemImage: "terminal.fill").font(.title2.bold()).padding(.vertical, 12)
                Text("Sessions").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                row("Local", icon: "terminal", selected: app.active == nil) { app.select(nil) }
                ForEach(app.sessions) { tab in
                    row(tab.title, icon: tab.destination.tmux.isEmpty ? "desktopcomputer" : "rectangle.on.rectangle",
                        selected: tab === app.active, subtitle: tab.activity.report?.label ?? tab.phase.rawValue) { app.select(tab) }
                        .contextMenu { actions(tab) }
                }
                row("New SSH", icon: "plus") { app.show(.ssh(nil)) }
                if !app.saved.isEmpty {
                    row("Saved servers", icon: "server.rack") { app.show(.servers) }
                        .accessibilityIdentifier("sidebar.servers")
                }
                Divider().padding(.vertical, 4)
                row("Agent activity", icon: "waveform", subtitle: app.flagged.isEmpty ? nil : "\(app.flagged.count) need attention") { app.show(.activity) }
                if let tab = app.active, tab.phase == .connected {
                    row("Remote files", icon: "folder") { app.show(.files(tab)) }
                    row("Git diff", icon: "arrow.left.arrow.right") { app.show(.diff(tab)) }
                }
                row("Workspaces", icon: "square.grid.2x2") { app.show(.spaces) }
                row("Find", icon: "magnifyingglass") { app.beginSearch() }
                    .accessibilityIdentifier("sidebar.find")
                Button { app.show(.network) } label: {
                    rowLabel("Tailscale", icon: TailnetStatusIcon())
                }
                .accessibilityLabel("Tailscale")
                .accessibilityValue(networkAccessibilityValue)
                .accessibilityIdentifier("sidebar.tailscale")
                row("Settings", icon: "gearshape") { app.show(.settings) }
                    .accessibilityIdentifier("sidebar.settings")
                if !app.peers.isEmpty {
                    Divider().padding(.vertical, 4)
                    Text("Tailnet devices").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    ForEach(app.peers) { peer in
                        row(peer.name, icon: "desktopcomputer") { app.show(.ssh(peer)) }
                    }
                }
            }.padding(18)
        }.background(app.theme.surface.ignoresSafeArea()).foregroundStyle(.primary)
    }

    private var networkAccessibilityValue: String {
        switch app.status {
        case "Off": return "Disconnected"
        case "Running": return "Connected"
        case "NeedsLogin": return "Sign in required"
        case "NeedsMachineAuth": return "Awaiting approval"
        default: return app.status
        }
    }

    private func row(_ title: String, icon: String, selected: Bool = false, subtitle: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            rowLabel(title, icon: Image(systemName: icon).foregroundStyle(app.theme.accent), selected: selected, subtitle: subtitle)
        }
    }

    private func rowLabel(_ title: String, icon: some View, selected: Bool = false, subtitle: String? = nil) -> some View {
        HStack {
            icon.frame(width: 24)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline).lineLimit(1).truncationMode(.middle)
                if let subtitle { Text(subtitle).font(.caption2).foregroundStyle(subtitle == "Connected" ? app.theme.positive : Ink.secondary) }
            }
            Spacer(minLength: 0)
        }
        .padding(11).frame(minHeight: 44)
        .background(selected ? app.theme.selected : Ink.clear, in: RoundedRectangle(cornerRadius: 10))
        .contentShape(Rectangle())
    }
}

struct TerminalInputBar: View {
    @EnvironmentObject var app: Workspace

    var body: some View {
        // Keep the PTY the same size when the selection controls appear.
        KeyRow()
            .disabled(app.active != nil && app.active?.phase != .connected)
            .opacity(app.selectionActive ? 0 : 1)
            .allowsHitTesting(!app.selectionActive)
            .accessibilityHidden(app.selectionActive)
            .overlay {
                if app.selectionActive {
                    SelectionBar().frame(maxHeight: .infinity).background(app.theme.surface)
                }
            }
    }
}

struct KeyRow: View {
    @EnvironmentObject var app: Workspace
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var failure: SnippetFailure?
    private var keys: [String] {
        app.settings.layout == .custom ? app.settings.custom : app.settings.layout.keys
    }

    var body: some View {
        HStack(spacing: 5) {
            Button {
                let term = app.terminal
                if term.isFirstResponder { _ = term.resignFirstResponder() } else { _ = term.becomeFirstResponder() }
            } label: {
                Image(systemName: "keyboard").font(.title3).frame(width: 43, height: 44)
            }.accessibilityLabel("Toggle keyboard")
            if let tab = app.active {
                Button {
                    _ = app.terminal.resignFirstResponder()
                    app.sheet = .agents(tab)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "text.bubble")
                        if sizeClass != .compact { Text("Agent") }
                    }.font(.subheadline.weight(.medium))
                        .padding(.horizontal, 9).frame(height: 34).background(app.theme.accent.opacity(0.13), in: RoundedRectangle(cornerRadius: 8))
                        .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }.accessibilityLabel("Agent")
            }
            ScrollView(.horizontal) {
                LazyHStack(spacing: 6) {
                    ForEach(keys, id: \.self) { key in
                        Button {
                            app.terminal.stopMouseMomentum()
                            if key == "Ctrl" { app.control.toggle(); return }
                            let bytes = TerminalPreferences.bytes(for: key, applicationCursor: app.terminal.getTerminal().applicationCursor)
                            app.send(source: app.terminal, data: bytes[...])
                        } label: {
                            Text(key).font(.system(size: 14, weight: .medium, design: .monospaced))
                                .frame(minWidth: 42, minHeight: 34)
                                .foregroundStyle(key == "Ctrl" && app.control ? app.theme.onAccent : Ink.primary)
                                .background(key == "Ctrl" && app.control ? app.theme.accent : app.theme.selected,
                                            in: RoundedRectangle(cornerRadius: 8))
                                .frame(height: 44).contentShape(Rectangle())
                        }
                    }
                    ForEach(app.snippets.filter(\.pinned)) { snippet in
                        Button {
                            do { try app.insertSnippet(snippet) }
                            catch { failure = SnippetFailure(error, copy: snippet.text) }
                        } label: {
                            Text(snippet.label).font(.footnote.monospaced()).lineLimit(1).frame(maxWidth: 160).padding(.horizontal, 10)
                                .frame(minHeight: 34).background(app.theme.selected, in: RoundedRectangle(cornerRadius: 8))
                                .frame(height: 44).contentShape(Rectangle())
                        }
                    }
                }
            }.scrollIndicators(.hidden).frame(height: 44)
            Button { app.show(.snippets) } label: {
                Image(systemName: TerminalCommand.snippets.symbol).frame(width: 44, height: 44)
            }.accessibilityLabel("Code snippets")
                .accessibilityIdentifier("terminal.snippets")
            if app.active != nil {
                Button {
                    app.terminal.stopMouseMomentum()
                    app.control = false
                    app.send(source: app.terminal, data: [13])
                } label: {
                    Image(systemName: "return").font(.body.bold()).foregroundStyle(app.theme.onAccent)
                        .frame(width: 43, height: 34).background(app.theme.accent, in: RoundedRectangle(cornerRadius: 8))
                        .frame(height: 44).contentShape(Rectangle())
                }.accessibilityLabel("Return")
            }
        }.padding(.horizontal, 6).padding(.vertical, 3).background(app.theme.surface)
            .snippetAlert($failure)
    }
}

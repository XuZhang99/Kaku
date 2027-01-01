import SwiftUI
import SwiftTerm
import UniformTypeIdentifiers

extension Workspace {
    var focusedID: String { active?.id ?? PaneTree.localID }
    var hasPanes: Bool { panes.ids.count > 1 }

    func tab(_ id: String) -> RemoteTab? { sessions.first { $0.id == id } }

    func focusPane(_ id: String) {
        guard id == PaneTree.localID || tab(id) != nil else { return }
        select(tab(id))
    }

    func split(_ axis: SplitAxis, with id: String) {
        let original = focusedID
        guard panes.ids.count < PaneTree.maximumPanes, !panes.ids.contains(id),
              id == PaneTree.localID || tab(id) != nil else { return }
        panes = panes.replacing(original, by: .split(axis, 0.5, .leaf(original), .leaf(id)))
        maximized = false
        focusPane(id)
        sheet = nil
    }

    func removePane(_ id: String) {
        guard let remaining = panes.removing(id) else { return }
        panes = remaining
        maximized = false
        if focusedID == id { focusPane(remaining.ids.first ?? PaneTree.localID) }
    }

    func toggleZoom(_ id: String) {
        guard hasPanes else { return }
        focusPane(id)
        maximized.toggle()
    }
}

struct PaneView: View {
    @EnvironmentObject var app: Workspace
    var body: some View {
        GeometryReader { geo in
            let plan = app.panes.plan(geo.size, active: app.focusedID, maximize: app.maximized)
            ZStack(alignment: .topLeading) {
                ForEach(plan.panes) { pane in
                    let tab = app.tab(pane.id)
                    let focused = app.focusedID == pane.id
                    VStack(spacing: 0) {
                        if app.hasPanes {
                            PaneHeader(id: pane.id, tab: tab, focused: focused, collapsed: plan.panes.count == 1)
                        }
                        TerminalSurface(terminal: tab?.terminal ?? app.console)
                            .allowsHitTesting(focused && (tab == nil || tab?.phase == .connected || tab?.phase == .closed))
                            .padding(.horizontal, app.hasPanes ? 6 : 10).padding(.top, 5)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .overlay {
                                if !focused {
                                    // Focus first. Never pass the activating tap to a remote TUI.
                                    Color.clear.contentShape(Rectangle()).onTapGesture { app.focusPane(pane.id) }
                                        .accessibilityLabel("Focus " + (tab?.title ?? "Local"))
                                        .accessibilityAddTraits(.isButton)
                                }
                            }
                    }
                    .frame(width: pane.rect.width, height: pane.rect.height).clipped()
                    .onDrop(of: [.fileURL, .image, .data], isTargeted: nil) { providers in
                        guard let tab, tab.phase == .connected, app.sheet == nil, let provider = providers.first else { return false }
                        app.select(tab)
                        app.show(.upload(UploadContext(tab: tab, incoming: FileImport(provider))))
                        return true
                    }
                    .position(x: pane.rect.midX, y: pane.rect.midY)
                }
                ForEach(plan.dividers) { divider in
                    PaneDivider(bar: divider).position(x: divider.rect.midX, y: divider.rect.midY)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .coordinateSpace(name: "terminal-grid")
        }
    }
}

private struct PaneHeader: View {
    @EnvironmentObject private var app: Workspace
    let id: String
    let tab: RemoteTab?
    let focused: Bool
    let collapsed: Bool
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: tab == nil ? "terminal" : "desktopcomputer").font(.caption)
            Text(tab?.title ?? "Local").font(.caption.monospaced().weight(.semibold))
                .lineLimit(1).truncationMode(.middle)
            if let tab, tab.phase != .connected {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(app.theme.caution)
                    .accessibilityLabel(tab.phase.rawValue)
            }
            Spacer(minLength: 0)
            if collapsed {
                Menu {
                    ForEach(app.panes.ids, id: \.self) { pane in
                        Button(app.tab(pane)?.title ?? "Local", systemImage: pane == id ? "checkmark" : "rectangle") {
                            app.focusPane(pane)
                        }
                    }
                } label: {
                    Label("\(app.panes.ids.count)", systemImage: "square.stack.3d.up").font(.caption)
                }.accessibilityLabel("Visible panes")
            }
            if !collapsed || app.maximized {
                Button { app.toggleZoom(id) } label: {
                    Image(systemName: app.maximized ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                        .font(.caption).frame(width: 32, height: 34)
                }.accessibilityLabel(app.maximized ? "Restore panes" : "Maximize pane")
            }
            Button { app.removePane(id) } label: {
                Image(systemName: "minus.circle").frame(width: 32, height: 34)
            }.accessibilityLabel("Hide pane")
        }
        .padding(.leading, 8).padding(.trailing, 2)
        .frame(height: 34)
        .foregroundStyle(focused ? app.theme.accent : app.theme.text.opacity(0.8))
        .background(focused ? app.theme.selected : app.theme.surface)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { app.toggleZoom(id) }
        .onTapGesture { app.focusPane(id) }
    }
}

private struct PaneDivider: View {
    @EnvironmentObject var app: Workspace
    let bar: PaneTree.Divider
    @GestureState private var dragging = false
    var body: some View {
        let right = bar.axis == .right
        Rectangle().fill(app.theme.surface)
            .frame(width: bar.rect.width, height: bar.rect.height)
            .overlay {
                Capsule().fill(dragging ? app.theme.accent : app.theme.text.opacity(0.4))
                    .frame(width: right ? 3 : 42, height: right ? 42 : 3)
            }
            .frame(width: right ? 24 : bar.rect.width, height: right ? bar.rect.height : 24)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("terminal-grid"))
                .updating($dragging) { _, state, _ in state = true }
                .onChanged { gesture in
                    app.panes = app.panes.resized(bar.id, fraction: bar.fraction(at: gesture.location))
                })
            .onTapGesture(count: 2) { app.panes = app.panes.resized(bar.id, fraction: 0.5) }
            .accessibilityLabel("Resize panes")
            .accessibilityAdjustableAction { direction in
                let center = CGPoint(x: bar.rect.midX, y: bar.rect.midY)
                app.panes = app.panes.resized(bar.id, fraction: bar.fraction(at: center) + (direction == .increment ? 0.05 : -0.05))
            }
    }
}

struct SplitPicker: View {
    @EnvironmentObject var app: Workspace
    @Environment(\.dismiss) var dismiss
    let axis: SplitAxis
    var body: some View {
        NavigationStack {
            List {
                Section {
                    if !app.panes.ids.contains(PaneTree.localID) {
                        Button("Local", systemImage: "terminal") { app.split(axis, with: PaneTree.localID) }
                    }
                    ForEach(app.sessions.filter { !app.panes.ids.contains($0.id) }) { tab in
                        Button(tab.title, systemImage: "rectangle.on.rectangle") { app.split(axis, with: tab.id) }
                    }
                    Button("New SSH session", systemImage: "plus") { app.show(.splitSSH(axis, nil)) }
                } footer: {
                    Text("Drag a divider to resize or double-tap a pane title to zoom. When space is tight, use the pane menu to switch.")
                }.listRowBackground(app.theme.surface)
                if !app.peers.isEmpty {
                    Section("Tailscale") {
                        ForEach(app.peers) { peer in
                            Button(peer.name, systemImage: "network") { app.show(.splitSSH(axis, peer)) }
                        }
                    }.listRowBackground(app.theme.surface)
                }
            }
            .scrollContentBackground(.hidden).background(app.theme.base)
            .navigationTitle(axis.rawValue).navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Cancel") { dismiss() } }
        }
    }
}

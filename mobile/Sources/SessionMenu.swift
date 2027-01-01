import SwiftUI

/// Shared by the title button and the iPad sidebar's context menu.
struct SessionAction: Identifiable {
    let title: String
    let symbol: String
    var destructive = false
    let perform: () -> Void
    var id: String { title }

    static func items(for tab: RemoteTab, in app: Workspace, rename: @escaping (RemoteTab) -> Void) -> [Self] {
        var items: [Self] = []
        func open(_ screen: Workspace.Screen) {
            guard tab.phase == .connected, app.sessions.contains(where: { $0 === tab }) else { return }
            app.select(tab)
            app.show(screen)
        }
        if tab.phase == .connected {
            items.append(Self(title: "Git diff", symbol: "arrow.left.arrow.right") { open(.diff(tab)) })
            items.append(Self(title: "Remote files", symbol: "folder") { open(.files(tab)) })
            items.append(Self(title: "Upload", symbol: "arrow.up.doc") { open(.upload(UploadContext(tab: tab))) })
        }
        items.append(Self(title: "Project shortcuts", symbol: "folder.badge.gearshape") { app.show(.project(tab)) })
        if tab.hasLogin && tab.phase == .closed {
            items.append(Self(title: "Sign in again", symbol: "key") {
                if tab.phase == .closed { app.show(.authenticate(tab)) }
            })
        }
        items.append(Self(title: "Rename", symbol: "pencil") { rename(tab) })
        items.append(Self(title: "Close session", symbol: "xmark", destructive: true) { app.closing = tab })
        return items
    }
}

/// Replacing a visible UIMenu resets its scroll position. Install the menu
/// once and read the latest session list each time the button is opened.
struct SessionMenuButton: UIViewRepresentable {
    let app: Workspace
    let rename: (RemoteTab) -> Void

    func makeUIView(context: Context) -> UIButton {
        let button = UIButton(type: .custom)
        button.accessibilityLabel = "Switch sessions"
        button.showsMenuAsPrimaryAction = true
        button.menu = UIMenu(children: [UIDeferredMenuElement.uncached { complete in
            complete(elements())
        }])
        return button
    }

    func updateUIView(_ button: UIButton, context: Context) {
        let title = app.active?.title ?? "Local"
        if button.accessibilityValue != title { button.accessibilityValue = title }
    }

    private func elements() -> [UIMenuElement] {
        let accent = UIColor(app.theme.accent)
        func action(_ title: String, _ symbol: String, subtitle: String? = nil,
                    attributes: UIMenuElement.Attributes = [], perform: @escaping () -> Void) -> UIAction {
            var image = UIImage(systemName: symbol)
            if attributes.isEmpty {
                image = image?.withTintColor(accent, renderingMode: .alwaysOriginal)
            }
            return UIAction(title: title, subtitle: subtitle, image: image, attributes: attributes) { _ in perform() }
        }

        var sessions = [action("Local", app.active == nil ? "checkmark" : "terminal") { app.select(nil) }]
        for (index, tab) in app.sessions.enumerated() {
            sessions.append(action("\(index + 1)  \(tab.title)", tab === app.active ? "checkmark" : "desktopcomputer",
                                   subtitle: tab.destination.label + " · " + tab.phase.rawValue) { app.select(tab) })
        }
        var menu: [UIMenuElement] = [UIMenu(title: "Sessions", options: .displayInline, children: sessions)]
        if !app.saved.isEmpty {
            menu.append(action("Saved servers", "server.rack") { app.show(.servers) })
        }
        var layout = [action("Workspaces", "square.grid.2x2") { app.show(.spaces) }]
        let full = app.panes.ids.count >= PaneTree.maximumPanes
        for axis in SplitAxis.allCases {
            layout.append(action(axis.rawValue, axis.symbol, attributes: full ? .disabled : []) { app.show(.split(axis)) })
        }
        if app.hasPanes {
            layout.append(action(app.maximized ? "Restore panes" : "Maximize pane", "arrow.up.left.and.arrow.down.right") {
                app.maximized.toggle()
            })
            layout.append(action("Single pane", "rectangle") {
                app.panes = .leaf(app.focusedID)
                app.maximized = false
            })
        }
        menu.append(UIMenu(title: "Layout", options: .displayInline, children: layout))
        if let tab = app.active {
            let items = SessionAction.items(for: tab, in: app, rename: rename)
            menu.append(UIMenu(options: .displayInline, children: items.map { item in
                action(item.title, item.symbol, attributes: item.destructive ? .destructive : []) {
                    if app.active === tab { item.perform() }
                }
            }))
        }
        menu.append(UIMenu(options: .displayInline, children: [
            action("Agent activity", "waveform") { app.show(.activity) },
            action("Find", "magnifyingglass") { app.beginSearch() },
            action("Settings", "gearshape") { app.show(.settings) }
        ]))
        return menu
    }
}

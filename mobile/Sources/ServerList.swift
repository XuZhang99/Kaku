import SwiftUI

struct ServerLabel: View {
    @EnvironmentObject private var app: Workspace
    let server: Destination
    var inSettings = false

    var body: some View {
        HStack(spacing: 12) {
            if inSettings {
                if server.peer == nil { SettingsIcon.server }
                else { TailnetMark().scaleEffect(0.8).settingsTile(.gray) }
            } else {
                Group {
                    if server.peer == nil { Image(systemName: "server.rack") }
                    else { TailnetMark() }
                }
                .foregroundStyle(app.theme.accent)
                .frame(width: 24)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(server.label).foregroundStyle(.primary).lineLimit(1).truncationMode(.middle)
                Text(server.details).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

struct ServerRow: View {
    @EnvironmentObject private var app: Workspace
    let server: Destination
    var splitAxis: SplitAxis?

    var body: some View {
        Button { app.openSaved(server, splitAxis: splitAxis) } label: {
            HStack {
                ServerLabel(server: server)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }.frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("server." + server.id)
        .swipeActions(allowsFullSwipe: false) {
            Button("Forget", role: .destructive) { app.forget(server) }
        }
    }
}

struct ServerList: View {
    @EnvironmentObject private var app: Workspace
    var peer: Peer?
    var splitAxis: SplitAxis?
    @State private var query = ""

    private var servers: [Destination] {
        app.saved.filter {
            (peer == nil || $0.peer?.ip == peer?.ip) &&
            (query.isEmpty || ($0.label + " " + $0.details).localizedStandardContains(query))
        }
    }

    var body: some View {
        List {
            if servers.isEmpty {
                if query.isEmpty {
                    ContentUnavailableView("No saved servers", systemImage: "server.rack",
                        description: Text("Turn on Remember server when opening an SSH session."))
                } else {
                    ContentUnavailableView.search(text: query)
                }
            } else {
                Section {
                    ForEach(servers) { server in
                        ServerRow(server: server, splitAxis: splitAxis)
                    }
                } header: { Text("Most recent first") } footer: {
                    Text("Choose a server to sign in. Swipe left to forget it. Open sessions, workspaces and Keychain items are kept.")
                }.listRowBackground(app.theme.surface)
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: "Host, user, port or tmux session")
        .scrollContentBackground(.hidden).background(app.theme.base)
        .navigationTitle("Saved servers").navigationBarTitleDisplayMode(.inline)
    }
}

import SwiftUI

struct NetworkPanel: View {
    @EnvironmentObject var app: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var confirmStop = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 13) {
                        TailnetMark().foregroundStyle(app.theme.accent)
                        Text("Kaku Mobile").fontWeight(.medium)
                        Spacer()
                        Text(label).foregroundStyle(app.status == "Running" ? app.theme.positive : Ink.secondary)
                            .font(.subheadline)
                    }.padding(.vertical, 5)
                    if !app.running {
                        Button("Connect to Tailscale") { app.startNode() }
                    } else if let url = app.login {
                        Link("Sign in with Tailscale", destination: url)
                    } else if app.status != "Running" {
                        HStack { ProgressView(); Text("Waiting for Tailscale").foregroundStyle(.secondary) }
                    }
                } footer: {
                    Text("Kaku joins your tailnet as a separate device. SSH connections to these devices and their saved entries use Kaku’s built-in network.")
                }.listRowBackground(app.theme.surface)
                if app.status == "Running" {
                    Section {
                        if app.peers.isEmpty { Text("No devices visible").foregroundStyle(.secondary) }
                        ForEach(app.peers) { peer in
                            Button { app.sheet = .ssh(peer) } label: {
                                HStack {
                                    Image(systemName: "desktopcomputer").foregroundStyle(app.theme.accent)
                                    VStack(alignment: .leading) {
                                        Text(peer.name).foregroundStyle(.primary)
                                        Text(peer.ip).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if peer.online {
                                        Text("Online").font(.caption).foregroundStyle(app.theme.positive)
                                    }
                                    Image(systemName: "chevron.right").font(.caption2)
                                }
                            }
                        }
                    } header: { Text("Devices") }
                    .listRowBackground(app.theme.surface)
                }
                if app.running {
                    Section {
                        Button("Disconnect", role: .destructive) {
                            if app.usesTailnet { confirmStop = true } else { app.stopNode() }
                        }.disabled(app.status == "Stopping")
                    } footer: {
                        Text("Disconnecting keeps this device signed in. To revoke access, remove it from your Tailscale admin console.")
                    }.listRowBackground(app.theme.surface)
                }
            }
            .scrollContentBackground(.hidden)
            .background(app.theme.base)
            .navigationTitle("Tailscale")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .confirmationDialog("Close all Tailscale sessions and disconnect?", isPresented: $confirmStop, titleVisibility: .visible) {
                Button("Disconnect", role: .destructive) { app.stopNode() }
            }
        }
    }

    private var label: String {
        switch app.status {
        case "Running": return "Connected"
        case "NeedsLogin": return "Sign in"
        case "NeedsMachineAuth": return "Awaiting approval"
        default: return app.status
        }
    }
}

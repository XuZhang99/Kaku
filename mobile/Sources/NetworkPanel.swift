import SwiftUI

struct NetworkPanel: View {
    @EnvironmentObject var app: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var confirmStop = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        Label {
                            Text("Kaku Mobile").fontWeight(.medium)
                        } icon: {
                            TailnetStatusIcon().frame(width: 24)
                        }
                        Spacer()
                        Text(label).foregroundStyle(app.status == "Running" ? app.theme.positive : Ink.secondary)
                            .font(.subheadline)
                    }.padding(.vertical, 5)
                    if !app.running {
                        Button { app.startNode() } label: { Label("Connect to Tailscale", setting: .connect) }
                    } else if let url = app.login {
                        Link(destination: url) { Label("Sign in with Tailscale", setting: .signIn) }
                    } else if app.status != "Running" {
                        Label {
                            Text("Waiting for Tailscale").foregroundStyle(.secondary)
                        } icon: {
                            ProgressView().frame(width: 24).accessibilityHidden(true)
                        }
                    }
                } footer: {
                    Text("Kaku joins your tailnet as a separate device. SSH connections to these devices and their saved entries use Kaku’s built-in network.")
                }.listRowBackground(app.theme.surface)
                if app.status == "Running" {
                    Section {
                        if app.peers.isEmpty { Label("No devices visible", setting: .server).foregroundStyle(.secondary) }
                        ForEach(app.peers) { peer in
                            Button { app.sheet = .ssh(peer) } label: {
                                HStack {
                                    Label {
                                        VStack(alignment: .leading) {
                                            Text(peer.name).foregroundStyle(.primary)
                                            Text(peer.ip).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                                        }
                                    } icon: { SettingsIcon.device }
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
                        Button(role: .destructive) {
                            if app.usesTailnet { confirmStop = true } else { app.stopNode() }
                        } label: { Label("Disconnect", setting: .disconnect) }
                        .tint(.red)
                        .disabled(app.status == "Stopping")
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
        .tint(app.theme.accent)
        .preferredColorScheme(app.theme.scheme)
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

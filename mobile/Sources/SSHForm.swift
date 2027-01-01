import SwiftUI
import UniformTypeIdentifiers

struct SSHForm: View {
    @EnvironmentObject var app: Workspace
    @Environment(\.dismiss) private var dismiss
    let peer: Peer?
    let previous: Destination?
    let splitAxis: SplitAxis?
    let login: RemoteTab?
    @State private var host: String
    @State private var port: String
    @State private var user: String
    @State private var password = ""
    @State private var useKey = false
    @State private var key: Data?
    @State private var keyName = ""
    @State private var stored = false
    @State private var names = [String]()
    @State private var passphrase = ""
    @State private var importing = false
    @State private var reading = false
    @State private var deleting = false
    @State private var problem: String?
    @State private var tmuxEnabled: Bool
    @State private var tmux: String
    @State private var remember = false

    init(peer: Peer?, previous: Destination?, splitAxis: SplitAxis? = nil, login: RemoteTab? = nil) {
        self.splitAxis = splitAxis
        self.login = login
        self.peer = peer
        self.previous = previous
        _host = State(initialValue: previous?.host ?? "")
        _port = State(initialValue: String(previous?.port ?? 22))
        _user = State(initialValue: previous?.user ?? "")
        _tmuxEnabled = State(initialValue: previous?.tmux.isEmpty == false)
        _tmux = State(initialValue: previous?.tmux ?? "kaku")
    }

    private var pinned: Bool { previous?.pin.isEmpty == false }
    private var restoring: Bool { pinned && previous?.tmux.isEmpty == false }
    private var destination: String { peer?.ip ?? host.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var username: String { user.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canConnect: Bool {
        !destination.isEmpty && !username.isEmpty && (1...65535).contains(Int(port) ?? 0)
        && (!useKey || key != nil) && (!tmuxEnabled || Destination.valid(tmux)) && !reading
        && (peer == nil || app.peers.contains { $0.ip == peer?.ip })
    }

    var body: some View {
        NavigationStack {
            Form {
                if previous == nil && peer == nil && !app.saved.isEmpty { bookmarks.listRowBackground(app.theme.surface) }
                Section {
                    if let peer {
                        LabeledContent(peer.name, value: peer.ip)
                    } else {
                        TextField("Host or IP address", text: $host).keyboardType(.URL)
                    }
                    HStack { Text("Port"); TextField("22", text: $port).keyboardType(.numberPad).multilineTextAlignment(.trailing) }
                    TextField("Username", text: $user)
                } header: { Text(peer == nil ? "Direct SSH" : "SSH over Tailscale") } footer: {
                    if peer == nil && !pinned && splitAxis == nil {
                        Button("Use a Tailscale device") { app.sheet = .network }
                    } else if let peer, !app.peers.contains(where: { $0.ip == peer.ip }) {
                        Text("Start Tailscale before resuming this device.")
                    }
                }.disabled(pinned).listRowBackground(app.theme.surface)
                Section {
                    Picker("Authentication", selection: $useKey) {
                        Text("Password").tag(false)
                        Text("Private key").tag(true)
                    }.pickerStyle(.segmented)
                    if useKey { keyFields }
                    else { SecureField("Password (optional)", text: $password) }
                } header: { Text("Authentication") } footer: {
                    Text(useKey ? "Keys stay in memory unless saved to this device’s Keychain. Passphrases are never saved." :
                            "Leave blank for passwordless SSH. Passwords are held in memory until you close the session.")
                }.listRowBackground(app.theme.surface)
                Section {
                    Toggle("Use tmux", isOn: $tmuxEnabled)
                    if tmuxEnabled {
                        TextField("Session name", text: $tmux)
                        if !Destination.valid(tmux) {
                            Text("Use 1–64 letters or digits. Hyphens and underscores are allowed after the first character.")
                                .font(.caption).foregroundStyle(app.theme.caution)
                        }
                        if !pinned { Toggle("Remember destination", isOn: $remember) }
                    }
                } footer: {
                    if restoring { Text("Reattach to this exact session using the saved host fingerprint.") }
                    else if pinned { Text("Sign in again using the saved host fingerprint.") }
                    else if tmuxEnabled {
                        Text("Create or join this session on a server with tmux. Kaku retries dropped connections. Remembering saves the destination and verified host fingerprint only.")
                    }
                }.disabled(pinned).listRowBackground(app.theme.surface)
                if let peer, !app.peers.contains(where: { $0.ip == peer.ip }) {
                    Button("Open Tailscale") { app.sheet = .network }.listRowBackground(app.theme.surface)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            .scrollContentBackground(.hidden)
            .background(app.theme.base)
            .navigationTitle(restoring ? "Resume tmux" : pinned ? "Sign in" : "New SSH session").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(restoring ? "Resume" : "Connect", action: connect).disabled(!canConnect) }
            }
            .onAppear {
                names = KeyStore.names()
                if let alias = login?.keyAlias, names.contains(alias), let bytes = try? KeyStore.fetch(alias) {
                    useKey = true
                    choose(bytes, name: alias, saved: true)
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.item]) { result in
                guard case .success(let url) = result else { return }
                reading = true
                Task {
                    defer { reading = false }
                    do {
                        let bytes = try await Task.detached { try KeyStore.readFile(url) }.value
                        choose(bytes, name: url.lastPathComponent, saved: false)
                    } catch { problem = error.localizedDescription }
                }
            }
            .alert("SSH key", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("OK") { problem = nil }
            } message: { Text(problem ?? "") }
            .confirmationDialog("Delete this key from Keychain?", isPresented: $deleting, titleVisibility: .visible) {
                Button("Delete " + keyName, role: .destructive) {
                    do {
                        try KeyStore.delete(keyName)
                        names = KeyStore.names()
                        choose(nil, name: "", saved: false)
                    } catch { problem = error.localizedDescription }
                }
            }
        }
    }

    private var bookmarks: some View {
        Section("Resume tmux") {
            ForEach(app.saved) { item in
                Button {
                    if let splitAxis { app.sheet = .splitSSH(splitAxis, item.peer, item) }
                    else { app.sheet = .ssh(item.peer, item) }
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Label(item.tmux, systemImage: "rectangle.on.rectangle")
                        Text(item.label + " · " + String(item.port) + (item.peer == nil ? "" : " · Tailscale"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }.swipeActions {
                    Button("Forget", role: .destructive) { app.forget(item) }
                }
            }
        }
    }

    @ViewBuilder private var keyFields: some View {
        if !names.isEmpty {
            Menu("Choose from Keychain", systemImage: "key") {
                ForEach(names, id: \.self) { name in
                    Button(name) {
                        do { choose(try KeyStore.fetch(name), name: name, saved: true) }
                        catch { problem = error.localizedDescription }
                    }
                }
            }
        }
        Button("Import from Files", systemImage: "folder") { importing = true }.disabled(reading)
        if reading { ProgressView() }
        if let key {
            if stored {
                HStack {
                    Label(keyName, systemImage: "key.fill").lineLimit(1)
                    Spacer()
                    Button("Delete", systemImage: "trash", role: .destructive) { deleting = true }.labelStyle(.iconOnly)
                }
            } else {
                TextField("Key name", text: $keyName)
                Button("Save to Keychain") {
                    do {
                        try KeyStore.save(key, as: keyName)
                        names = KeyStore.names()
                        stored = true
                    } catch { problem = error.localizedDescription }
                }.disabled(keyName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            SecureField("Key passphrase (if encrypted)", text: $passphrase)
        }
    }

    private func choose(_ data: Data?, name: String, saved: Bool) {
        key = data
        keyName = name
        stored = saved
        passphrase = ""
    }

    private func connect() {
        guard canConnect else { return }
        let target = Destination(host: destination, port: Int(port) ?? 22, user: username, peer: peer,
                                 tmux: tmuxEnabled ? tmux : "", pin: pinned ? previous?.pin ?? "" : "")
        app.connect(target, password: useKey ? "" : password, key: useKey ? key : nil,
                    passphrase: useKey ? passphrase : "", attach: restoring, remember: remember,
                    keyAlias: useKey && stored ? keyName : nil, splitAxis: splitAxis, existing: login)
        password = ""
        key = nil
        passphrase = ""
    }
}

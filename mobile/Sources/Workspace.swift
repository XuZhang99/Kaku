import SwiftUI
import SwiftTerm
import KakuNet

private struct Event: Decodable {
    let type: String
    let retry: Bool?
    let id, value, login: String?
    let data: Data?
    let peers: [Peer]?
    let file: FileReply?
    enum CodingKeys: String, CodingKey {
        case file = "File"
        case retry = "Retry", type = "Type", id = "ID", value = "Value", login = "Login", data = "Data", peers = "Peers"
    }
}

struct TerminalSurface: UIViewRepresentable {
    let terminal: TerminalView
    func makeUIView(context: Context) -> TerminalView { terminal }
    func updateUIView(_ uiView: TerminalView, context: Context) {}
}

final class Workspace: NSObject, ObservableObject, TerminalViewDelegate {
    enum Screen: Identifiable {
        case activity, diff(RemoteTab)
        case snippets, saveSelection(String)
        case files(RemoteTab, String? = nil), preview(RemoteTab, TerminalReference), upload(UploadContext)
        case network, servers, themes, settings, palette, reference(TerminalReference), ssh(Peer?, Destination? = nil), agents(RemoteTab)
        case spaces, split(SplitAxis), splitSSH(SplitAxis, Peer?, Destination? = nil), authenticate(RemoteTab), project(RemoteTab)
        var id: String {
            switch self {
            case .files(let tab, _): return "files-" + tab.id
            case .preview(_, let item): return "preview-" + item.id.uuidString
            case .upload(let context): return context.id.uuidString
            case .diff(let tab): return "diff-" + tab.id
            case .activity: return "activity"
            case .snippets: return "snippets"
            case .saveSelection: return "saveSelection"
            case .spaces: return "spaces"
            case .split(let axis): return axis.rawValue
            case .splitSSH(let axis, let peer, let saved):
                return axis.rawValue + (saved.map { "saved-" + $0.id } ?? peer?.ip ?? "ssh")
            case .authenticate(let tab): return "login-" + tab.id
            case .project(let tab): return "project-" + tab.id
            case .network: return "network"
            case .servers: return "servers"
            case .themes: return "themes"
            case .settings: return "settings"
            case .palette: return "palette"
            case .reference(let ref): return ref.id.uuidString
            case .agents(let tab): return tab.id
            case .ssh(let peer, let saved):
                return "ssh-" + (saved.map { "saved-" + $0.id } ?? peer?.ip ?? "direct")
            }
        }
    }
    @Published var fileLocations = FileLocations.load()
    var fileCalls: [String: FileCall] = [:]
    @Published var panes: PaneTree = .leaf(PaneTree.localID)
    @Published var maximized = false
    @Published var spaces = SavedSpace.load()
    @Published var sheet: Screen? {
        didSet { if sheet != nil { terminal.stopMouseMomentum() } }
    }
    @Published var closing: RemoteTab?
    @Published var selectionActive = false
    @Published var searching = false
    @Published var settings = TerminalPreferences.load() {
        didSet {
            guard settings != oldValue else { return }
            settings.persist()
            settings.apply(console, previous: oldValue)
            for tab in sessions {
                settings.apply(tab.terminal, previous: oldValue)
                if !settings.openLinks { tab.browser = nil }
            }
        }
    }
    @Published var autoConnectTailscale = UserDefaults.standard.object(forKey: "tailscale.autoConnect") as? Bool ?? true {
        didSet { UserDefaults.standard.set(autoConnectTailscale, forKey: "tailscale.autoConnect") }
    }
    @Published var status = "Off"
    @Published var login: URL?
    @Published var peers: [Peer] = []
    @Published private(set) var sessions: [RemoteTab] = []
    @Published private(set) var active: RemoteTab?
    private let serverStore = ServerStore()
    @Published private(set) var saved = [Destination]()
    private let snippetStore = SnippetStore()
    @Published private(set) var snippets = [CodeSnippet]()
    @Published private(set) var snippetLoadFailed = false
    @Published var control = false
    @Published var serverError: String?
    private var local = LocalShell(root: URL.documentsDirectory)
    private(set) var foreground = true
    @Published var agentAlerts = UserDefaults.standard.bool(forKey: "activity.alerts") {
        didSet { UserDefaults.standard.set(agentAlerts, forKey: "activity.alerts") }
    }
    @Published private(set) var theme: Theme
    @Published private(set) var appearance: ThemePreferences
    private var systemScheme: ColorScheme
    weak var shortcutReceiver: ShortcutReceiver.Receiver?
    weak var snippetKeyboardTarget: TerminalView?
    let console: TerminalView
    var terminal: TerminalView { active?.terminal ?? console }
    var usesTailnet: Bool { sessions.contains { $0.destination.peer != nil } }
    var running: Bool { status != "Off" && !status.hasPrefix("Could not") }

    override init() {
        let prefs = ThemePreferences.load()
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let scheme: ColorScheme = scene?.traitCollection.userInterfaceStyle == .light ? .light : .dark
        systemScheme = scheme
        let current = prefs.resolve(scheme)
        appearance = prefs
        theme = current
        console = current.terminal()
        super.init()
        updateServers { try serverStore.load() }
        loadSnippets()
        StagedFile.cleanupOrphans()
        installNotifications()
        configure(console)
        console.feed(text: local.welcome)
        // Keep the blocking read off the main thread and apply events in order.
        DispatchQueue(label: "dev.kaku.net.events").async { [weak self] in
            while let raw = KakuNext() {
                let bytes = Data(bytes: raw, count: strlen(raw))
                free(raw)
                guard let event = try? JSONDecoder().decode(Event.self, from: bytes) else { continue }
                DispatchQueue.main.sync { self?.receive(event) }
            }
        }
        // Once per app launch. Foregrounding after a manual disconnect must
        // not restart the node, and enabling the preference never signs in.
        if autoConnectTailscale { startNode(automatic: true) }
    }

    func loadSnippets() {
        do {
            snippets = try snippetStore.load(migrating: settings.snippets)
            if !settings.snippets.isEmpty { settings.snippets = [] }
            snippetLoadFailed = false
        } catch {
            snippetLoadFailed = true
        }
    }

    func saveSnippet(_ item: CodeSnippet) throws {
        guard !snippetLoadFailed else { throw CocoaError(.fileReadUnknown) }
        snippets = try snippetStore.save(item)
    }

    func deleteSnippet(_ item: CodeSnippet) throws {
        snippets = try snippetStore.delete(item)
    }

    func insertSnippet(_ item: CodeSnippet) throws {
        if let active, active.phase != .connected { throw CodeSnippet.Problem.disconnected }
        let bytes = try item.input(bracketed: active?.terminal.getTerminal().bracketedPasteMode == true)
        if active == nil && bytes.count > local.remainingInputBytes { throw CodeSnippet.Problem.localLimit }
        terminal.stopMouseMomentum()
        stopSearch()
        if terminal.hasActiveSelection { terminal.clearSelection() }
        control = false
        send(source: terminal, data: bytes[...])
    }

    func changeAppearance(_ edit: (inout ThemePreferences) -> Void) {
        var next = appearance
        edit(&next)
        guard next != appearance else { return }
        appearance = next
        next.save()
        refreshTheme()
    }

    func systemChanged(_ scheme: ColorScheme) {
        systemScheme = scheme
        refreshTheme()
    }

    private func refreshTheme() {
        let next = appearance.resolve(systemScheme)
        guard next.name != theme.name else { return }
        theme = next
        next.apply(to: console)
        for tab in sessions { next.apply(to: tab.terminal) }
    }

    func command(_ action: String, _ values: [String: Any] = [:], tab: RemoteTab? = nil) {
        var body = values
        body["Action"] = action
        body["ID"] = tab?.attempt ?? ""
        body["Token"] = tab?.id ?? ""
        guard let bytes = try? JSONSerialization.data(withJSONObject: body) else { return }
        String(decoding: bytes, as: UTF8.self).withCString { KakuCommand($0) }
    }

    func startNode(automatic: Bool = false) {
        guard !running else { return }
        do {
            var dir = URL.applicationSupportDirectory.appendingPathComponent("Tailnet", isDirectory: true)
            if automatic && !FileManager.default.fileExists(atPath: dir.path) { return }
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
            var v = URLResourceValues()
            v.isExcludedFromBackup = true
            try dir.setResourceValues(v)
            status = "Starting"
            command("start", ["Dir": dir.path, "AutoStart": automatic])
        } catch { status = "Could not prepare storage" }
    }

    func stopNode() {
        for tab in sessions where tab.destination.peer != nil { close(tab) }
        status = "Stopping"
        login = nil
        peers = []
        command("stop")
    }

    func select(_ tab: RemoteTab?) {
        guard tab == nil || sessions.contains(where: { $0 === tab }) else { return }
        let target = tab?.id ?? PaneTree.localID
        if !panes.ids.contains(target) {
            panes = panes.replacing(focusedID, by: .leaf(target))
        }
        guard tab !== active else { return }
        _ = terminal.resignFirstResponder()
        control = false
        stopSearch()
        active = tab
        selectionActive = terminal.hasActiveSelection
    }

    func close(_ tab: RemoteTab) {
        guard let index = sessions.firstIndex(where: { $0 === tab }) else { return }
        tab.retry?.cancel()
        tab.retry = nil
        endActivity(tab)
        failFiles(tab)
        command("close", tab: tab)
        tab.terminal.terminalDelegate = nil
        // The display link retains its target even while paused off screen.
        tab.terminal.updateUiClosed()
        sessions.remove(at: index)
        if hasPanes, panes.ids.contains(tab.id) { removePane(tab.id) }
        else if active === tab { select(sessions.isEmpty ? nil : sessions[min(index, sessions.count - 1)]) }
    }

    func forget(_ destination: Destination) {
        updateServers {
            let remaining = try serverStore.forget(destination.id)
            // In-flight attempts and background tmux retries must not undo Forget.
            for tab in sessions where tab.destination.sameTarget(as: destination) {
                tab.remember = false
            }
            return remaining
        }
    }

    private func updateServers(_ change: () throws -> [Destination]) {
        do { saved = try change() }
        catch ServerStore.Problem.changedHost {
            serverError = "The saved host fingerprint differs. Verify the change with the server owner before forgetting the old entry."
        } catch {
            serverError = "Check available storage and try again while the device is unlocked. Existing entries were left unchanged."
        }
    }

    func openSaved(_ server: Destination, splitAxis: SplitAxis? = nil) {
        // Refresh a renamed peer without converting an offline one to direct SSH.
        let peer = server.peer.map { known in peers.first { $0.ip == known.ip } ?? known }
        if let splitAxis { show(.splitSSH(splitAxis, peer, server)) }
        else { show(.ssh(peer, server)) }
    }

    func addTab(_ destination: Destination) -> RemoteTab {
        let tab = RemoteTab(destination, theme: theme)
        configure(tab.terminal)
        sessions.append(tab)
        return tab
    }

    func connect(_ destination: Destination, password: String = "", key: Data? = nil,
                 passphrase: String = "", attach: Bool = false, remember: Bool = true,
                 keyAlias: String? = nil, splitAxis: SplitAxis? = nil, existing: RemoteTab? = nil) {
        if let existing {
            guard sessions.contains(where: { $0 === existing }), existing.phase == .locked || existing.phase == .closed,
                  destination.sameTarget(as: existing.destination), existing.destination.pin == destination.pin else { return }
        }
        var target = destination
        // Typing a saved endpoint again uses the same fingerprint check as
        // picking it from the list, including for another user or tmux name.
        if destination.pin.isEmpty, let known = saved.first(where: { $0.sameServer(as: destination) }) {
            target.pin = known.pin
        }
        let tab = existing ?? addTab(target)
        tab.remember = remember
        sheet = nil
        if let axis = splitAxis, panes.ids.count < PaneTree.maximumPanes {
            split(axis, with: tab.id)
        } else { select(tab) }
        authenticate(tab, password: password, key: key, passphrase: passphrase, keyAlias: keyAlias, attach: attach)
    }

    func authenticate(_ tab: RemoteTab, password: String = "", key: Data? = nil, passphrase: String = "",
                      keyAlias: String? = nil, attach: Bool) {
        tab.destination.keySource = key == nil ? nil : (keyAlias.map(Destination.KeySource.keychain) ?? .imported)
        tab.quickLogin = password.isEmpty && passphrase.isEmpty && (key == nil || keyAlias != nil)
        let destination = tab.destination
        var body: [String: Any] = ["Host": destination.host, "User": destination.user, "Port": destination.port,
                                  "Tail": destination.peer != nil, "Tmux": destination.tmux, "Pin": destination.pin,
                                  "Attach": attach]
        if let key {
            body["Key"] = key.base64EncodedString()
            body["Passphrase"] = Data(passphrase.utf8).base64EncodedString()
        } else { body["Password"] = password }
        open(tab, body)
    }

    private func open(_ tab: RemoteTab, _ options: [String: Any]? = nil) {
        tab.retry?.cancel()
        tab.retry = nil
        tab.activity.reset()
        tab.comparison = nil
        tab.phase = options == nil ? .restoring : .connecting
        if options == nil {
            // A new PTY must explicitly enable paste and cursor modes.
            tab.terminal.feed(text: "\u{1b}[?2004l\u{1b}[?1l")
        }
        tab.attempt = UUID().uuidString
        tab.message = ""
        var body = options ?? [:]
        let dims = tab.terminal.getTerminal().getDims()
        body["Cols"] = dims.cols
        body["Rows"] = dims.rows
        command(options == nil ? "resume" : "open", body, tab: tab)
    }

    func verify(_ tab: RemoteTab, allow: Bool) {
        guard tab === active, tab.phase == .verify else { return }
        if !allow { close(tab); return }
        tab.phase = .authenticating
        command("verify", ["Allow": true], tab: tab)
    }

    func reconnect(_ tab: RemoteTab) {
        guard tab.phase == .closed || tab.phase == .waiting || tab.phase == .locked,
              sessions.contains(where: { $0 === tab }) else { return }
        if tab.hasLogin {
            tab.failures = 0
            open(tab)
        } else if !tab.destination.pin.isEmpty {
            show(.authenticate(tab))
        } else {
            sheet = .ssh(tab.destination.peer, tab.destination)
            close(tab)
        }
    }

    func foregroundChanged(_ value: Bool) {
        foreground = value
        guard value else {
            console.stopMouseMomentum()
            for tab in sessions { tab.terminal.stopMouseMomentum() }
            return
        }
        for tab in sessions {
            if tab.phase == .connected { command("probe", tab: tab) }
            if tab.phase == .waiting && tab.retry == nil { schedule(tab) }
        }
    }

    private func schedule(_ tab: RemoteTab) {
        tab.phase = .waiting
        guard foreground else { return }
        let delay = 1 << tab.failures
        tab.retry = Task { @MainActor [weak self, weak tab] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            guard let self, let tab, tab.phase == .waiting, !Task.isCancelled else { return }
            tab.retry = nil
            guard self.foreground else { return }
            tab.failures += 1
            self.open(tab)
        }
    }

    // The Tailscale monitor sends a snapshot every two seconds. Publishing
    // unchanged values also refreshes unrelated controls, including open menus.
    func updateNetwork(status value: String?, peers devices: [Peer]?, login link: String?) {
        if status == "Stopping", value != "Off" { return }
        let nextStatus = value ?? "Off"
        let nextPeers = devices ?? []
        var nextLogin: URL?
        if let link, let url = URL(string: link), url.scheme == "https",
           url.host == "login.tailscale.com", url.user == nil, url.password == nil, url.port == nil {
            nextLogin = url
        }
        if status != nextStatus { status = nextStatus }
        if peers != nextPeers { peers = nextPeers }
        if login != nextLogin { login = nextLogin }
    }

    private func receive(_ event: Event) {
        if event.type == "network" {
            updateNetwork(status: event.value, peers: event.peers, login: event.login)
            return
        }
        guard let tab = sessions.first(where: { $0.attempt == event.id }) else { return }
        switch event.type {
        case "file", "transfer":
            if let reply = event.file { fileReply(reply, from: tab, progress: event.type == "transfer") }
        case "output":
            if let bytes = event.data {
                (tab.terminal as? KakuTerminal)?.feedHost(bytes)
                inspectLater(tab)
            }
        case "fingerprint":
            tab.fingerprint = event.value ?? ""
            tab.phase = .verify
        case "ready":
            tab.phase = .connected
            tab.hasLogin = true
            tab.connectedAt = Date()
            tab.destination.pin = event.value ?? ""
            if tab.remember {
                tab.remember = false
                updateServers { try serverStore.record(tab.destination) }
            }
            let size = tab.terminal.getTerminal().getDims()
            sizeChanged(source: tab.terminal, newCols: size.cols, newRows: size.rows)
        case "end":
            if tab.phase == .connected, Date().timeIntervalSince(tab.connectedAt) > 20 { tab.failures = 0 }
            endActivity(tab)
            failFiles(tab)
            tab.message = event.value ?? "Session ended"
            tab.phase = .closed
            if tab === active { control = false }
            _ = tab.terminal.resignFirstResponder()
            if event.retry == true, !tab.destination.tmux.isEmpty, tab.hasLogin, tab.failures < settings.retries {
                schedule(tab)
            }
        default: break
        }
    }

    // A PTY can send a capability query before SSH reports "ready". Go queues
    // replies in wire order. Keep them separate from Ctrl and user input.
    func respond(_ source: TerminalView, data: ArraySlice<UInt8>) {
        guard let tab = sessions.first(where: { $0.terminal === source }),
              [.authenticating, .connecting, .restoring, .connected].contains(tab.phase) else { return }
        command("write", ["Data": Data(data).base64EncodedString()], tab: tab)
    }

    func send(source: TerminalView, data: ArraySlice<UInt8>) {
        var bytes = Data(data)
        if control && source === terminal {
            control = false
            if bytes.count == 1, let b = bytes.first, (64...126).contains(b) { bytes = Data([b & 31]) }
        }
        if source === console {
            let text = local.accept(bytes)
            if !text.isEmpty { console.feed(text: text) }
        } else if let tab = sessions.first(where: { $0.terminal === source }), tab.phase == .connected {
            command("write", ["Data": bytes.base64EncodedString()], tab: tab)
        }
    }

    // Treat prompt text as one paste. Never append a Return or pass through
    // escape sequences. A raw newline could execute a command in a shell.
    @discardableResult
    func insert(_ text: String, into tab: RemoteTab) -> Bool {
        let bracketed = tab.terminal.getTerminal().bracketedPasteMode
        guard tab === active, tab.phase == .connected,
              let bytes = AgentInput.encode(text, bracketed: bracketed) else { return false }
        control = false
        send(source: tab.terminal, data: bytes[...])
        return true
    }

    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        guard let tab = sessions.first(where: { $0.terminal === source }),
              tab.phase == .connected, newCols > 0, newRows > 0 else { return }
        command("resize", ["Cols": newCols, "Rows": newRows], tab: tab)
    }
    func scrolled(source: TerminalView, position: Double) {}
    func localPreview(_ name: String) throws -> String { try local.preview(name) }
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
}

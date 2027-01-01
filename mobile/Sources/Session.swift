import SwiftUI
import SwiftTerm

@Observable final class RemoteTab: Identifiable {
    enum Phase: String {
        case locked = "Sign in", connecting = "Connecting", verify = "Verify host", authenticating = "Signing in"
        case connected = "Connected", closed = "Disconnected", waiting = "Retrying", restoring = "Reconnecting"
    }
    let id = UUID().uuidString
    let terminal: TerminalView
    var destination: Destination
    var phase = Phase.connecting
    var attempt = ""
    var name = ""
    var title: String { name.isEmpty ? (destination.tmux.isEmpty ? destination.label : destination.tmux) : name }
    var message = ""
    var fingerprint = ""
    var hasLogin = false
    var remember = false
    var failures = 0
    var connectedAt = Date()
    var retry: Task<Void, Never>?
    var agent = AgentInput.codex
    var browser: AgentBrowser?
    var draft = ""
    let activity = SessionActivity()
    var comparison: GitComparison?
    var project = SessionProject()
    var keyAlias: String? {
        if case let .keychain(name) = destination.keySource { return name }
        return nil
    }
    var restoredID: String?
    var quickLogin = false

    init(_ destination: Destination, theme: Theme) {
        terminal = theme.terminal()
        self.destination = destination
    }
}

enum AgentInput: String, CaseIterable, Codable {
    case codex = "Codex", claude = "Claude Code"
    var commands: [String] {
        self == .codex ? ["codex", "codex resume", "codex resume --last"] :
                         ["claude", "claude --resume", "claude --continue"]
    }
    var shortcuts: [String] {
        ["/status", "/model", "/compact", "/resume"] + (self == .codex ? ["/diff", "/review"] : ["/context", "/cost"])
    }
    static func encode(_ text: String, bracketed: Bool) -> [UInt8]? {
        guard !text.isEmpty, text.utf8.count <= 32768,
              text.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) || (bracketed && $0 == "\n") })
        else { return nil }
        return Array((bracketed ? "\u{1b}[200~" + text + "\u{1b}[201~" : text).utf8)
    }
}

import SwiftUI
import SwiftTerm

// A user can save verified destinations in a bookmark or a named workspace.
struct Destination: Codable, Identifiable {
    var id = UUID().uuidString
    var host: String
    var port: Int
    var user: String
    var peer: Peer?
    var tmux: String
    var pin = ""

    var label: String { user + "@" + (peer?.name ?? host) }
    func sameTarget(as other: Destination) -> Bool {
        host == other.host && port == other.port && user == other.user &&
        (peer == nil) == (other.peer == nil) && tmux == other.tmux
    }
    static func valid(_ name: String) -> Bool {
        (1...64).contains(name.utf8.count) && name.utf8.enumerated().allSatisfy { index, b in
            (65...90).contains(b) || (97...122).contains(b) || (48...57).contains(b) ||
            (index > 0 && (b == 45 || b == 95))
        }
    }
    private static var file: URL { URL.applicationSupportDirectory.appending(path: "tmux.json") }
    static func load() -> [Destination] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        return (try? JSONDecoder().decode([Destination].self, from: data)) ?? []
    }
    static func persist(_ list: [Destination]) throws {
        try FileManager.default.createDirectory(at: URL.applicationSupportDirectory, withIntermediateDirectories: true)
        try JSONEncoder().encode(list).write(to: file, options: [.atomic, .completeFileProtection])
    }
}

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
    var remember: Bool
    var failures = 0
    var connectedAt = Date()
    var retry: Task<Void, Never>?
    var agent = AgentInput.codex
    var draft = ""
    let activity = SessionActivity()
    let assistant = AssistantChat()
    var comparison: GitComparison?
    var project = SessionProject()
    var keyAlias: String?
    var restoredID: String?
    var quickLogin = false

    init(_ destination: Destination, remember: Bool, theme: Theme) {
        terminal = theme.terminal()
        self.destination = destination
        self.remember = remember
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

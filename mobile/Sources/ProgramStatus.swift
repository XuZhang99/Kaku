import Foundation

// Mirror the desktop OSC 7501 root record. Child activity must not change
// the status of the whole pane. Treat all display text as untrusted.
struct ProgramStatus: Equatable {
    enum State: String {
        case idle, working, blocked, done, error, clear
        var attention: Bool { self == .blocked || self == .error }
        var label: String {
            switch self {
            case .working: return "Working"
            case .blocked: return "Needs input"
            case .done: return "Done"
            case .error: return "Error"
            case .idle: return "Idle"
            case .clear: return "No report"
            }
        }
        var symbol: String {
            switch self {
            case .working: return "hourglass"
            case .blocked: return "hand.raised"
            case .done: return "checkmark.circle"
            case .error: return "exclamationmark.triangle"
            case .idle: return "pause"
            case .clear: return "terminal"
            }
        }
    }
    enum Source: String {
        case program = "OSC 7501", progress = "OSC 9", screen = "Inferred from terminal", bell = "Terminal bell"
    }

    var state: State
    var source: Source = .program
    var app: String?
    var kind: String?
    var progress: Int?
    var title: String?
    var message: String?

    var label: String {
        switch kind {
        case "permission": return "Needs permission"
        case "question": return "Has a question"
        case "auth": return "Sign in needed"
        default: return source == .bell ? "Bell" : state.label
        }
    }

    var application: String? {
        switch app?.lowercased() {
        case "codex", "codex-cli": return "Codex"
        case "claude", "claude-code": return "Claude Code"
        default: return app
        }
    }

    static func clean(_ text: String, maxLength: Int = 192) -> String {
        let scalars = text.unicodeScalars.filter {
            switch $0.value {
            case 0...31, 127...159, 0x061c, 0x200b...0x200f, 0x2028...0x202e, 0x2060...0x2069, 0xfeff: return false
            default: return true
            }
        }
        return String(String(scalars).prefix(maxLength)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private enum Invalid: Error { case text }

    private static func decode(_ encoded: String?, max: Int) throws -> String? {
        guard let encoded, !encoded.isEmpty else { return nil }
        let size = encoded.utf8.count
        guard size <= (max + 2) / 3 * 4, size % 4 != 1 else { throw Invalid.text }
        let padded = encoded + String(repeating: "=", count: (4 - size % 4) % 4)
        guard let data = Data(base64Encoded: padded), data.count <= max,
              data.base64EncodedString() == padded,
              let value = String(data: data, encoding: .utf8),
              !value.unicodeScalars.contains(where: { $0.value < 32 || (127...159).contains($0.value) })
        else { throw Invalid.text }
        let safe = clean(value, maxLength: max)
        return safe.isEmpty ? nil : safe
    }

    static func parse(_ bytes: ArraySlice<UInt8>) -> Self? {
        guard bytes.count <= 4087, !bytes.contains(59), let raw = String(bytes: bytes, encoding: .utf8) else { return nil }
        func name(_ byte: UInt8) -> Bool {
            (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte) || [43, 45, 46, 95].contains(byte)
        }
        var fields: [String: String] = [:]
        for pair in raw.split(separator: ":") {
            guard let equal = pair.firstIndex(of: "=") else { continue }
            let key = pair[..<equal].trimmingCharacters(in: .whitespaces)
            let value = pair[pair.index(after: equal)...].trimmingCharacters(in: .whitespaces)
            guard (1...16).contains(key.utf8.count), key.utf8.allSatisfy({ (97...122).contains($0) }),
                  value.utf8.allSatisfy({ name($0) || [44, 47, 61].contains($0) }) else { continue }
            fields[key] = value
        }
        guard let state = State(rawValue: fields["state"] ?? ""), (fields["id"] ?? "").isEmpty else { return nil }
        var result = Self(state: state)
        if let app = fields["app"], !app.isEmpty {
            guard app.utf8.count <= 32, app.utf8.allSatisfy(name) else { return nil }
            result.app = app
        }
        if state == .blocked, let kind = fields["kind"], ["auth", "permission", "question"].contains(kind) {
            result.kind = kind
        }
        if state == .working || state == .blocked, let value = Int(fields["progress"] ?? ""), (0...100).contains(value) {
            result.progress = value
        }
        do {
            result.title = try decode(fields["title"], max: 192)
            result.message = try decode(fields["msg"], max: 2048)
        } catch { return nil }
        return result
    }

    static func progressReport(_ value: String) -> Self? {
        let fields = value.components(separatedBy: ";")
        guard fields.count >= 2, fields[0] == "4" else { return nil }
        let states: [String: State] = ["0": .clear, "1": .working, "2": .error, "3": .working, "4": .blocked]
        guard let state = states[fields[1]] else { return nil }
        let percent = fields.count == 3 && fields[1] != "3" ? Int(fields[2]) : nil
        return Self(state: state, source: .progress, progress: percent.flatMap { (0...100).contains($0) ? $0 : nil })
    }

    static func infer(_ screen: String, title: String, hint: String?, prior: State?) -> Self? {
        let visible = screen.lowercased()
        let heading = title.lowercased()
        let app: String
        if heading.contains("claude code") || visible.contains("claude code") { app = "claude-code" }
        else if heading.contains("codex") || visible.contains("openai codex") { app = "codex" }
        else if let hint { app = hint }
        else { return nil }
        let recent = String(visible.suffix(1400))
        if recent.contains("would you like to run the following command") ||
            recent.contains("do you want to proceed?") || recent.contains("do you want to allow") ||
            recent.contains("allow this action?") || recent.contains("would you like to make the following edits") {
            return Self(state: .blocked, source: .screen, app: app, kind: "permission")
        }
        if recent.contains("esc to interrupt") || recent.contains("ctrl+c to interrupt") ||
            recent.contains("esc to cancel") {
            return Self(state: .working, source: .screen, app: app)
        }
        if recent.contains("api error:") || recent.contains("error: stream disconnected") {
            return Self(state: .error, source: .screen, app: app)
        }
        if prior == .working || prior == .blocked {
            if recent.contains("? for shortcuts") || recent.contains("context left") || recent.contains("context remaining") {
                return Self(state: .done, source: .screen, app: app)
            }
        }
        return nil
    }
}

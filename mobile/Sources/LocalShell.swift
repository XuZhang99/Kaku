import Foundation

/// Small, in-process file console. It never runs a subprocess or evaluates a script.
final class LocalShell {
    private let root: URL
    private var directory: URL
    private var input = ""
    private var history: [String] = []
    private var position = 0
    private let fm = FileManager.default
    private let esc = "\u{1b}["
    private var suffix = ""
    private var lastCR = false
    var remainingInputBytes: Int { max(0, 4096 - input.utf8.count - suffix.utf8.count) }

    init(root: URL) {
        self.root = root.standardizedFileURL.resolvingSymlinksInPath()
        directory = self.root
    }

    private var path: String {
        "~" + directory.path.dropFirst(root.path.count)
    }

    private var prompt: String {
        "\(esc)95m\(path)\(esc)0m \(esc)32m❯\(esc)0m "
    }

    var welcome: String {
        let mark = [
            "█  █  ▄▀▀▄  █  █  █  █",
            "█▄▀   █▄▄█  █▄▀   █  █",
            "█ ▀▄  █  █  █ ▀▄  ▀▄▄▀"
        ].map { "  " + $0 }.joined(separator: "\r\n")
        return "\r\n\(esc)95m\(mark)\(esc)0m\r\n\r\n" +
            "  Local workspace\r\n  \(esc)90mType \(esc)36mhelp\(esc)90m for commands or tap + for SSH.\(esc)0m\r\n\r\n" + prompt
    }

    private enum Problem: String, Error {
        case outside = "Path outside workspace"
        case arguments = "Check arguments with help"
        case exists = "File already exists"
        case text = "Expected a UTF-8 text file under 64 KB"
        case missing = "No such directory"
    }

    /// Refuse symbolic links in any component, including dangling final links.
    private func resolve(_ name: String) throws -> URL {
        var url = name.hasPrefix("/") || name == "~" || name.hasPrefix("~/") ? root : directory
        for part in name.split(separator: "/") {
            if part == "." || part == "~" { continue }
            if part == ".." {
                guard url.path != root.path else { throw Problem.outside }
                url.deleteLastPathComponent()
            } else {
                url.appendPathComponent(String(part))
                if (try? fm.destinationOfSymbolicLink(atPath: url.path)) != nil { throw Problem.outside }
            }
        }
        let normalized = url.standardizedFileURL.resolvingSymlinksInPath()
        guard normalized.path == root.path || normalized.path.hasPrefix(root.path + "/") else { throw Problem.outside }
        return normalized
    }

    func preview(_ name: String) throws -> String {
        try preview(resolve(name))
    }

    private func preview(_ url: URL) throws -> String {
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard values.isRegularFile == true, (values.fileSize ?? Int.max) < 65536,
              let text = try? String(contentsOf: url, encoding: .utf8) else { throw Problem.text }
        return text
    }

    private func run(_ command: String) throws -> String {
        var args = command.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !args.isEmpty else { return "" }
        let cmd = args.removeFirst()
        func one() throws -> URL {
            guard args.count == 1 else { throw Problem.arguments }
            return try resolve(args[0])
        }
        switch cmd {
        case "help":
            return """
            Local commands
              pwd   ls [dir]   cd [dir]
              mkdir dir   touch file   cat file
              echo text   echo text > newfile
              date   whoami   history   clear
            ↑ ↓ history   ^C cancel   ^L clear
            Files stay in this app's Documents.
            Connect with SSH for a full shell.
            """
        case "pwd": return path
        case "ls":
            let list = try fm.contentsOfDirectory(at: args.isEmpty ? directory : one(), includingPropertiesForKeys: [.isDirectoryKey])
            return list.map { $0.lastPathComponent + ($0.hasDirectoryPath ? "/" : "") }.sorted().joined(separator: "\n")
        case "cd":
            let url = try args.isEmpty ? root : one()
            var dir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &dir), dir.boolValue else { throw Problem.missing }
            directory = url
        case "mkdir": try fm.createDirectory(at: one(), withIntermediateDirectories: false)
        case "touch":
            let url = try one()
            if !fm.fileExists(atPath: url.path) { try Data().write(to: url, options: .withoutOverwriting) }
        case "echo":
            if let i = args.firstIndex(of: ">") {
                guard i + 2 == args.count else { throw Problem.arguments }
                let url = try resolve(args[i+1])
                guard !fm.fileExists(atPath: url.path) else { throw Problem.exists }
                let text = args[..<i].joined(separator: " ") + "\n"
                try Data(text.utf8).write(to: url, options: .withoutOverwriting)
            } else { return args.joined(separator: " ") }
        case "cat":
            let text = try preview(one())
            return text.hasSuffix("\n") ? String(text.dropLast()) : text
        case "whoami": return "local"
        case "date": return Date().formatted(date: .long, time: .standard)
        case "history": return history.enumerated().map { "\($0.offset+1)  \($0.element)" }.joined(separator: "\n")
        default: return "Unknown command. Type help or open SSH."
        }
        return ""
    }

    func accept(_ data: Data) -> String {
        var out = ""
        var sequence = ""
        func redraw() {
            out += "\r\(esc)2K" + prompt + input
            if !suffix.isEmpty { out += "\u{1b}7" + suffix + "\u{1b}8" }
        }
        for s in String(decoding: data, as: UTF8.self).unicodeScalars {
            if s == "\n" && lastCR { lastCR = false; continue }
            lastCR = s == "\r"
            if !sequence.isEmpty {
                sequence.unicodeScalars.append(s)
                if sequence == "\u{1b}[" || sequence == "\u{1b}O" { continue }
                if sequence.count == 3 && (s == "A" || s == "B") {
                    suffix = ""
                    position = min(history.count, max(0, position + (s == "A" ? -1 : 1)))
                    input = position < history.count ? history[position] : ""
                    redraw()
                } else if sequence.count == 3 && s == "D" && !input.isEmpty {
                    suffix.insert(input.removeLast(), at: suffix.startIndex)
                    redraw()
                } else if sequence.count == 3 && s == "C" && !suffix.isEmpty {
                    input.append(suffix.removeFirst())
                    redraw()
                }
                if sequence.count == 2 || s.value >= 64 || sequence.count > 12 { sequence = "" }
                continue
            }
            switch s.value {
            case 27: sequence = "\u{1b}"
            case 3: input = ""; suffix = ""; position = history.count; out += "^C\r\n" + prompt
            case 4:
                if !suffix.isEmpty { suffix.removeFirst(); redraw() }
            case 1: suffix = input + suffix; input = ""; redraw()
            case 5: input += suffix; suffix = ""; redraw()
            case 12: out += "\(esc)2J\(esc)H"; redraw()
            case 8, 127:
                if !input.isEmpty { input.removeLast(); redraw() }
            case 10, 13:
                let command = (input + suffix).trimmingCharacters(in: .whitespaces)
                input = ""
                suffix = ""
                if !command.isEmpty {
                    history.append(command)
                    if history.count > 100 { history.removeFirst() }
                }
                position = history.count
                if command == "clear" { out += "\(esc)2J\(esc)H" + prompt; continue }
                out += "\r\n"
                do {
                    let result = try run(command)
                    if !result.isEmpty {
                        let safe = result.unicodeScalars.filter { $0 == "\n" || $0 == "\t" || !CharacterSet.controlCharacters.contains($0) }
                        out += String(safe).replacingOccurrences(of: "\n", with: "\r\n") + "\r\n"
                    }
                } catch {
                    out += "\(esc)31m" + ((error as? Problem)?.rawValue ?? "File operation failed") + "\(esc)0m\r\n"
                }
                out += prompt
            default:
                if !CharacterSet.controlCharacters.contains(s), s.utf8.count <= remainingInputBytes {
                    input.unicodeScalars.append(s)
                    if suffix.isEmpty { out.unicodeScalars.append(s) } else { redraw() }
                }
            }
        }
        return out
    }
}

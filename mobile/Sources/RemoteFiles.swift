import Foundation
import SwiftUI

struct RemoteItem: Decodable, Identifiable {
    let name: String
    let kind: String
    let size: Int64
    let date: Int64
    var id: String { name }
    var folder: Bool { kind == "folder" }
    var regular: Bool { kind == "file" }

    var symbol: String {
        if folder { return "folder.fill" }
        if kind == "link" { return "link" }
        switch (name as NSString).pathExtension.lowercased() {
        case "png", "jpg", "jpeg", "heic", "gif", "webp": return "photo"
        case "swift", "go", "py", "rs", "js", "jsx", "ts", "tsx", "c", "h", "cpp", "css", "html": return "chevron.left.forwardslash.chevron.right"
        case "json", "yaml", "yml", "toml": return "curlybraces"
        case "zip", "tar", "gz": return "archivebox"
        default: return "doc.text"
        }
    }
}

struct FileReply: Decodable {
    let id: String
    let path, revision, error: String?
    let entries: [RemoteItem]?
    let data: Data?
    let bytes, total: Int64?
    let truncated: Bool?
}

struct FileIssue: LocalizedError {
    var errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

final class FileCall {
    let attempt: String
    let continuation: CheckedContinuation<FileReply, Error>
    let progress: ((Int64, Int64) -> Void)?
    var timeout: Task<Void, Never>?
    init(_ attempt: String, _ continuation: CheckedContinuation<FileReply, Error>, progress: ((Int64, Int64) -> Void)?) {
        self.attempt = attempt
        self.continuation = continuation
        self.progress = progress
    }
}

// Key by authenticated endpoint, distinct from tmux tab or shell directory.
struct FileEndpoint: Hashable, Codable {
    let host, user, pin: String
    let port: Int
    let tailnet: Bool
    init(_ target: Destination) {
        host = target.host
        user = target.user
        pin = target.pin
        port = target.port
        tailnet = target.peer != nil
    }
}

struct FileLocations: Codable, Equatable {
    var favorites: [String] = []
    var uploadFolder = "~"
    var hostRoot = ""
    var containerRoot = ""

    static var file: URL { URL.applicationSupportDirectory.appending(path: "file-locations.json") }
    static func load() -> [FileEndpoint: FileLocations] {
        guard let data = try? Data(contentsOf: file) else { return [:] }
        return (try? JSONDecoder().decode([FileEndpoint: FileLocations].self, from: data)) ?? [:]
    }

    static func clean(_ path: String) -> String {
        var p = path
        while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
        return p
    }

    static func valid(_ path: String) -> Bool {
        !path.isEmpty && path.utf8.count <= 4096 &&
        !path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) &&
        ProgramStatus.clean(path, maxLength: 4096) == path
    }

    static func validName(_ s: String) -> Bool {
        valid(s) && s != "." && s != ".." && !s.contains("/") && s.utf8.count <= 255
    }

    static func child(_ name: String, in path: String) -> String {
        (path == "/" ? "/" : clean(path) + "/") + name
    }

    var valid: Bool {
        guard Self.valid(uploadFolder) else { return false }
        if hostRoot.isEmpty && containerRoot.isEmpty { return true }
        return [hostRoot, containerRoot].allSatisfy {
            $0.hasPrefix("/") && Self.valid($0) && !$0.split(separator: "/").contains(where: { $0 == "." || $0 == ".." })
        }
    }

    private func map(_ value: String, from: String, to: String) -> String {
        guard valid, !from.isEmpty, !to.isEmpty else { return value }
        let source = Self.clean(from), dest = Self.clean(to)
        if value == source { return dest }
        let prefix = source == "/" ? "/" : source + "/"
        guard value.hasPrefix(prefix) else { return value }
        let rest = String(value.dropFirst(prefix.count))
        guard !rest.split(separator: "/").contains("..") else { return value }
        return Self.child(rest, in: dest)
    }

    // A mapping describes an existing shared mount. Never create containers,
    // execute docker commands or guess that two paths are interchangeable.
    func forTerminal(_ hostPath: String) -> String { map(hostPath, from: hostRoot, to: containerRoot) }
    func forHost(_ terminalPath: String) -> String { map(terminalPath, from: containerRoot, to: hostRoot) }
}

extension Workspace {
    func locations(_ tab: RemoteTab) -> FileLocations {
        fileLocations[FileEndpoint(tab.destination)] ?? FileLocations()
    }

    func setLocations(_ value: FileLocations, for tab: RemoteTab) throws {
        guard !tab.destination.pin.isEmpty, value.valid else { throw FileIssue("Check the folder and mapping.") }
        var updated = fileLocations
        updated[FileEndpoint(tab.destination)] = value
        try FileManager.default.createDirectory(at: URL.applicationSupportDirectory, withIntermediateDirectories: true)
        try JSONEncoder().encode(updated).write(to: FileLocations.file, options: [.atomic, .completeFileProtection])
        fileLocations = updated
    }

    func remotePath(_ value: String, tab: RemoteTab) -> String {
        let locations = locations(tab)
        if value == "~" || value.hasPrefix("~/") { return value }
        if value.hasPrefix("/") { return locations.forHost(value) }
        let base = tab.activity.cwd ?? tab.project.folder
        if base.isEmpty { return value }
        return locations.forHost(FileLocations.child(value, in: base))
    }

    @MainActor func file(_ kind: String, on tab: RemoteTab, path: String, name: String? = nil,
                         data: Data? = nil, revision: String? = nil, temp: URL? = nil,
                         progress: ((Int64, Int64) -> Void)? = nil) async throws -> FileReply {
        guard tab.phase == .connected, sessions.contains(where: { $0 === tab }) else {
            throw FileIssue("Reconnect to this SSH session first.")
        }
        try Task.checkCancellation()
        let id = UUID().uuidString
        let attempt = tab.attempt
        var payload: [String: Any] = ["id": id, "kind": kind, "path": path]
        payload["name"] = name
        payload["revision"] = revision
        payload["data"] = data?.base64EncodedString()
        payload["temp"] = temp?.lastPathComponent
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let call = FileCall(attempt, continuation, progress: progress)
                fileCalls[id] = call
                call.timeout = Task { @MainActor [weak self, weak tab] in
                    do { try await Task.sleep(for: .seconds(temp == nil ? 36 : 606)) } catch { return }
                    guard let self, let tab else { return }
                    self.cancelFile(id, tab: tab, error: FileIssue("Operation timed out. Refresh and check the server."))
                }
                command("file", ["File": payload], tab: tab)
            }
        } onCancel: { [weak self, weak tab] in
            Task { @MainActor in
                guard let self, let tab else { return }
                self.cancelFile(id, tab: tab, error: CancellationError())
            }
        }
    }

    private func cancelFile(_ id: String, tab: RemoteTab, error: Error) {
        guard let call = fileCalls.removeValue(forKey: id) else { return }
        if call.attempt == tab.attempt { command("cancelFile", ["File": ["id": id]], tab: tab) }
        call.timeout?.cancel()
        call.continuation.resume(throwing: error)
    }

    func fileReply(_ reply: FileReply, from tab: RemoteTab, progress: Bool) {
        guard let call = fileCalls[reply.id], call.attempt == tab.attempt else { return }
        if progress {
            call.progress?(reply.bytes ?? 0, reply.total ?? 0)
            return
        }
        fileCalls.removeValue(forKey: reply.id)
        call.timeout?.cancel()
        if let error = reply.error { call.continuation.resume(throwing: FileIssue(error)) }
        else { call.continuation.resume(returning: reply) }
    }

    func failFiles(_ tab: RemoteTab) {
        for (id, call) in fileCalls where call.attempt == tab.attempt {
            fileCalls.removeValue(forKey: id)
            call.timeout?.cancel()
            call.continuation.resume(throwing: FileIssue("SSH disconnected. Reconnect and check the remote file."))
        }
    }

    func insertPath(_ path: String, tab: RemoteTab, attempt: String) -> Bool {
        guard tab === active, tab.attempt == attempt, FileLocations.valid(path) else { return false }
        return insert(ShellPath.quote(locations(tab).forTerminal(path)), into: tab)
    }
}

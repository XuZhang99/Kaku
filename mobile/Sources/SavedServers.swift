import Foundation

struct Peer: Codable, Identifiable, Equatable {
    let name: String
    let ip: String
    let online: Bool
    var id: String { ip }
    enum CodingKeys: String, CodingKey { case name = "Name", ip = "IP", online = "Online" }
}

// A destination can name a Keychain item, never the key or its passphrase.
// Older tmux bookmarks and workspace snapshots have no keySource field.
struct Destination: Codable, Identifiable, Equatable {
    enum KeySource: Codable, Equatable {
        case imported
        case keychain(String)
    }

    var id = UUID().uuidString
    var host: String
    var port: Int
    var user: String
    var peer: Peer?
    var tmux: String
    var pin = ""
    var keySource: KeySource?

    var label: String { user + "@" + (peer?.name ?? host) }
    var route: String { peer == nil ? "Direct SSH" : "Tailscale" }
    var details: String {
        let address = peer == nil ? "Port \(port)" : "\(host.contains(":") ? "[\(host)]" : host):\(port)"
        return route + " · " + address + (tmux.isEmpty ? "" : " · tmux " + tmux)
    }

    // A host key belongs to the endpoint. Accounts and named tmux sessions
    // are separate choices, even when they share that host key.
    func sameServer(as other: Destination) -> Bool {
        host.caseInsensitiveCompare(other.host) == .orderedSame && port == other.port &&
        (peer == nil) == (other.peer == nil)
    }
    func sameTarget(as other: Destination) -> Bool {
        sameServer(as: other) && user == other.user && tmux == other.tmux
    }
    static func valid(_ name: String) -> Bool {
        (1...64).contains(name.utf8.count) && name.utf8.enumerated().allSatisfy { index, b in
            (65...90).contains(b) || (97...122).contains(b) || (48...57).contains(b) ||
            (index > 0 && (b == 45 || b == 95))
        }
    }
    var isVerified: Bool {
        !id.isEmpty && !pin.isEmpty && !host.isEmpty && !user.isEmpty &&
        (1...65535).contains(port) && (peer == nil || peer?.ip == host) &&
        (tmux.isEmpty || Self.valid(tmux))
    }
}

struct ServerStore {
    // Keep the original location so an upgrade preserves all named sessions.
    let file: URL
    init(directory: URL = .applicationSupportDirectory) {
        file = directory.appending(path: "tmux.json")
    }

    func load() throws -> [Destination] {
        let data: Data
        do { data = try Data(contentsOf: file) }
        catch CocoaError.fileReadNoSuchFile { return [] }
        let items = try JSONDecoder().decode([Destination].self, from: data)
        guard items.allSatisfy(\.isVerified), Set(items.map(\.id)).count == items.count else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return items
    }

    enum Problem: Error { case unverified, changedHost }

    func record(_ destination: Destination) throws -> [Destination] {
        guard destination.isVerified else { throw Problem.unverified }
        // Read before modifying so a locked or damaged file is never replaced
        // with an empty list. A concurrent login cannot replace a known pin.
        var items = try load()
        guard !items.contains(where: { $0.sameServer(as: destination) && $0.pin != destination.pin }) else {
            throw Problem.changedHost
        }
        var entry = destination
        if let old = items.first(where: { $0.sameTarget(as: entry) }) {
            entry.id = old.id
            items.removeAll { $0.sameTarget(as: entry) }
        } else if items.contains(where: { $0.id == entry.id }) {
            entry.id = UUID().uuidString
        }
        items.insert(entry, at: 0)
        return try write(items)
    }

    func forget(_ id: String) throws -> [Destination] {
        try write(load().filter { $0.id != id })
    }

    private func write(_ items: [Destination]) throws -> [Destination] {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(items).write(to: file, options: [.atomic, .completeFileProtection])
        return items
    }
}

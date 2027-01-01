import Foundation

@main enum SavedServersTests {
    static func main() throws {
        let directory = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
            .appending(path: "servers-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ServerStore(directory: directory)
        var items = try store.load()
        precondition(items.isEmpty && !FileManager.default.fileExists(atPath: store.file.path))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        // A bookmark written by build 9 has neither authentication metadata
        // nor a separate saved-server database.
        let legacy = #"[{"id":"original","host":"Build.test","user":"dev","port":22,"tmux":"project","pin":"verified"}]"#
        try Data(legacy.utf8).write(to: directory.appending(path: "tmux.json"))
        items = try store.load()
        precondition(items.count == 1 && items[0].keySource == nil && items[0].tmux == "project")
        let first = items[0]
        var direct = Destination(host: "build.test", port: 22, user: "dev", peer: nil, tmux: "", pin: "verified")
        direct.keySource = .keychain("work")
        items = try store.record(direct)
        precondition(items == [direct, first])
        let reloaded = try ServerStore(directory: directory).load()
        precondition(reloaded == items)
        var updated = direct
        updated.id = UUID().uuidString
        updated.host = "BUILD.TEST"
        updated.keySource = .imported
        items = try store.record(updated)
        precondition(items.count == 2 && items[0].id == direct.id && items[0].keySource == .imported)
        var other = direct
        other.user = "ops"
        items = try store.record(other)
        precondition(items.count == 3 && items.first?.user == "ops")
        other.port = 2222
        other.pin = "second-service"
        items = try store.record(other)
        precondition(items.count == 4 && items.first?.port == 2222)
        items = try store.record(first)
        precondition(items.first == first && items.count == 4)

        let peer = Peer(name: "build", ip: "100.64.0.1", online: true)
        var tail = Destination(host: peer.ip, port: 22, user: "dev", peer: peer, tmux: "", pin: "tail")
        items = try store.record(tail)
        let local = Destination(host: peer.ip, port: 22, user: "dev", peer: nil, tmux: "", pin: "direct")
        items = try store.record(local)
        precondition(items.count == 6 && items[1] == tail && items[0] == local)
        precondition(!tail.sameServer(as: local))
        tail.peer = Peer(name: "renamed", ip: peer.ip, online: false)
        items = try store.record(tail)
        precondition(items.count == 6 && items[0].label == "dev@renamed" && items[0].id == tail.id)

        let original = try Data(contentsOf: store.file)
        var changed = direct
        changed.pin = "untrusted"
        do { _ = try store.record(changed); preconditionFailure("Replaced a known fingerprint") }
        catch ServerStore.Problem.changedHost {}
        for invalid in 0...5 {
            var bad = tail
            switch invalid {
            case 0: bad.pin = ""
            case 1: bad.host = "100.64.0.2"
            case 2: bad.port = 0
            case 3: bad.user = ""
            case 4: bad.tmux = "invalid name"
            default: bad.port = 65536
            }
            do { _ = try store.record(bad); preconditionFailure("Saved an invalid server") }
            catch ServerStore.Problem.unverified {}
        }
        let unchanged = try Data(contentsOf: store.file)
        precondition(unchanged == original)
        items = try store.forget(first.id)
        let afterDeleting = try store.load()
        precondition(items == afterDeleting && items.count == 5 && !items.contains(first))
        for server in items { _ = try store.forget(server.id) }
        let empty = try store.load()
        precondition(empty.isEmpty)

        for damaged in ["unreadable", String(legacy.dropLast()) + "," + String(legacy.dropFirst())] {
            try Data(damaged.utf8).write(to: store.file)
            do { _ = try store.record(direct); preconditionFailure("Overwrote damaged bookmarks") } catch {}
            do { _ = try store.forget(direct.id); preconditionFailure("Truncated damaged bookmarks") } catch {}
            let preserved = try String(contentsOf: store.file, encoding: .utf8)
            precondition(preserved == damaged)
        }
        print("PASS: saved SSH servers, old tmux bookmarks, stable ordering, routing, host keys and safe removal")
    }
}

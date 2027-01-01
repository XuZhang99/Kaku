import Foundation

struct CodeSnippet: Identifiable, Codable, Equatable {
    var id = UUID().uuidString
    var label = ""
    var text = ""
    var pinned = true

    enum Problem: String, LocalizedError {
        case name = "Enter a name up to 48 characters."
        case empty = "Enter some code to insert."
        case length = "Code must fit in 32 KB."
        case control = "Remove terminal escape sequences or control characters."
        case plain = "This terminal does not support bracketed paste. Copy the snippet to use it in an editor, or insert a single line without tabs."
        case localLimit = "This snippet would exceed the local command line limit of 4 KB."
        case disconnected = "Connect to the session before inserting code."
        var errorDescription: String? { rawValue }
    }

    var normalized: Self {
        var item = self
        item.label = label.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.utf8.contains(13) {
            item.text = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        }
        return item
    }

    var requiresBrackets: Bool { text.utf8.contains { $0 == 10 || $0 == 13 || $0 == 9 } }

    var problem: Problem? {
        if label.isEmpty || label.count > 48 || label.rangeOfCharacter(from: .controlCharacters) != nil { return .name }
        if text.isEmpty { return .empty }
        if text.utf8.count > 32768 { return .length }
        if text.unicodeScalars.contains(where: {
            $0 != "\n" && $0 != "\t" && CharacterSet.controlCharacters.contains($0)
        }) { return .control }
        return nil
    }

    func matches(_ query: String) -> Bool {
        query.isEmpty || label.localizedCaseInsensitiveContains(query) || text.localizedCaseInsensitiveContains(query)
    }

    // Never send a literal Return or unbracketed tab to a command prompt.
    func input(bracketed: Bool) throws -> [UInt8] {
        let item = normalized
        if let problem = item.problem { throw problem }
        if bracketed { return Array(("\u{1b}[200~" + item.text + "\u{1b}[201~").utf8) }
        guard !item.requiresBrackets else { throw Problem.plain }
        return Array(item.text.utf8)
    }
}

extension CodeSnippet {
    // The original single-line shortcuts had the same id, label and text.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        label = try values.decode(String.self, forKey: .label)
        text = try values.decode(String.self, forKey: .text)
        pinned = try values.decodeIfPresent(Bool.self, forKey: .pinned) ?? true
    }
}

struct SnippetStore {
    let file: URL
    init(directory: URL = .applicationSupportDirectory) {
        file = directory.appending(path: "snippets.json")
    }

    func load(migrating legacy: [CodeSnippet] = []) throws -> [CodeSnippet] {
        let data: Data
        do { data = try Data(contentsOf: file) }
        catch CocoaError.fileReadNoSuchFile {
            if !legacy.isEmpty { try write(legacy) }
            return legacy
        }
        let items = try JSONDecoder().decode([CodeSnippet].self, from: data)
        guard Set(items.map(\.id)).count == items.count else { throw CocoaError(.fileReadCorruptFile) }
        return items
    }

    func save(_ snippet: CodeSnippet) throws -> [CodeSnippet] {
        let item = snippet.normalized
        if let problem = item.problem { throw problem }
        var items = try load()
        if let index = items.firstIndex(where: { $0.id == item.id }) { items[index] = item }
        else { items.insert(item, at: 0) }
        try write(items)
        return items
    }

    func delete(_ item: CodeSnippet) throws -> [CodeSnippet] {
        let items = try load().filter { $0.id != item.id }
        try write(items)
        return items
    }

    private func write(_ items: [CodeSnippet]) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(items).write(to: file, options: [.atomic, .completeFileProtection])
    }
}

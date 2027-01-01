import Foundation

@main
enum CodeSnippetTests {
    static func main() throws {
        let directory = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
            .appending(path: "snippets-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SnippetStore(directory: directory)
        let legacy = try JSONDecoder().decode([CodeSnippet].self, from:
            Data(#"[{"id":"old","label":"Status","text":"git status"}]"#.utf8))
        let imported = try store.load(migrating: legacy)
        precondition(imported == legacy && imported[0].pinned)
        let plain = try imported[0].input(bracketed: false)
        precondition(plain == Array("git status".utf8))
        var code = CodeSnippet(label: "  Build  ", text: "if test -d src; then\r\n\tmake 测试\rfi", pinned: false)
        let saved = try store.save(code)
        precondition(saved.count == 2 && saved[0].label == "Build" && !saved[0].pinned)
        precondition(saved[0].matches("BUILD") && saved[0].matches("测试"))
        let packet = try code.input(bracketed: true)
        precondition(packet == Array("\u{1b}[200~if test -d src; then\n\tmake 测试\nfi\u{1b}[201~".utf8))
        for text in ["cmd\n", "a\rb", "a\r\nb", "\t", "a\tb"] {
            precondition((try? CodeSnippet(label: "Example", text: text).input(bracketed: false)) == nil)
        }
        for text in ["", "\u{1b}[201~", "exit\u{7f}", "\u{9b}201~", "a\u{0}b", String(repeating: "字", count: 10923)] {
            precondition((try? CodeSnippet(label: "Example", text: text).input(bracketed: true)) == nil)
        }
        precondition((try? store.save(CodeSnippet(label: " ", text: "code"))) == nil)
        code.pinned = true
        code.label = "Rebuild"
        let updated = try store.save(code)
        precondition(updated.count == 2 && updated[0].id == saved[0].id && updated[0].pinned)
        let reopened = try store.load(migrating: legacy)
        precondition(reopened == updated)
        _ = try store.delete(legacy[0])
        let remaining = try store.load(migrating: legacy)
        precondition(remaining == [code.normalized])
        let invalid = Data("damaged".utf8)
        try invalid.write(to: store.file)
        precondition((try? store.save(code)) == nil && (try? store.delete(code)) == nil)
        let bytes = try Data(contentsOf: store.file)
        precondition(bytes == invalid)
        print("PASS: snippet migration, editing, storage, search, exact paste bytes and unsafe input rejection")
    }
}

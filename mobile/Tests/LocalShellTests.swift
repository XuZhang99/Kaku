import Foundation

@main
enum LocalShellTests {
    static func main() throws {
        let fm = FileManager.default
        let sandbox = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
            .appending(path: "shell-\(UUID().uuidString)")
        let dir = sandbox.appendingPathComponent("Docs")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: sandbox) }
        let shell = LocalShell(root: dir)
        @discardableResult func send(_ text: String) -> String { shell.accept(Data(text.utf8)) }
        precondition(send("help\r").contains("Local commands"))
        send("mkdir work\rcd work\recho 你好 > demo\r")
        precondition(send("cat demo\r").contains("\r\n你好\r\n"))
        precondition(send("echo other > demo\r").contains("File already exists"))
        precondition(send("cd ../..\r").contains("outside workspace"))
        send("cd\r")
        try fm.createSymbolicLink(at: dir.appendingPathComponent("outside"), withDestinationURL: sandbox)
        precondition(send("touch outside/test\r").contains("outside workspace"))
        precondition(!fm.fileExists(atPath: sandbox.appendingPathComponent("test").path))
        precondition(send("echo 消息\u{7f}试\r").contains("\r\n消试\r\n"))
        precondition(send("\u{1b}[A\r").contains("消试"))
        precondition(send("echo cancel\u{3}pwd\r").contains("\r\n~\r\n"))
        precondition(send("echo ac\u{1b}[Db\r").contains("\r\nabc\r\n"))
        precondition(send("echo a字c\u{1b}[D\u{1b}[D\u{4}\r").contains("\r\nac\r\n"))
        precondition(send("echo 字\u{1b}[D汉\u{1b}[C!\r").contains("\r\n汉字!\r\n"))
        print("PASS: file commands, Unicode, history, cancellation, workspace boundaries")
    }
}

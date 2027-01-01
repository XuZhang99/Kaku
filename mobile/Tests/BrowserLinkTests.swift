import Foundation

@main enum BrowserLinkTests {
    static func main() throws {
        let target = "https://example.org/review?a=%2F&b=42#L4"
        for valid in [target, "http://localhost:8080/", "https://[::1]:8443/", "https://example.org/文档", "HTTPS://example.org"] {
            precondition(BrowserLink.hasWebScheme(valid))
            precondition(BrowserLink.url(valid) != nil, valid)
        }
        for invalid in ["", "file:///tmp/local", "javascript:alert(1)", "ssh://example.org",
                        "https:///a", "https://name:pass@example.org", "https://example.org@other.example",
                        "https://example.org:99999", "https://example.org\\@other.example", "https://%20",
                        "https://example.org%40other.example", "https://%2F",
                        target + "\u{1b}", target + "\u{202e}", target + " ", target + "\n",
                        target + String(repeating: "x", count: BrowserLink.byteLimit)] {
            precondition(BrowserLink.url(invalid) == nil, invalid)
        }
        for host in ["localhost", "dev.localhost", "127.0.0.2", "[::1]"] {
            precondition(BrowserLink.isLoopback(URL(string: "http://\(host):3000")!))
        }
        precondition(!BrowserLink.isLoopback(URL(string: "https://127.0.0.1.example.org")!))
        let login = "https://example.org/signin?redirect_uri=http%3A%2F%2Flocalhost%3A1455%2Fauth"
        precondition(BrowserLink.hasLoopbackCallback(URL(string: login)!))
        precondition(!BrowserLink.hasLoopbackCallback(URL(string: target)!))

        let browser = AgentBrowser()
        let now = ContinuousClock.now
        let data = Array("\(browser.id);\(target)".utf8)[...]
        precondition(AgentBrowser().request(data) == nil)
        precondition(browser.request(Array("\(browser.id);file:///tmp".utf8)[...]) == nil)
        precondition(browser.request(data, now: now)?.absoluteString == target)
        precondition(browser.request(data, now: now + .seconds(1)) == nil)
        precondition(browser.request(data, now: now + .seconds(3)) != nil)
        precondition(browser.launchPrefix.rangeOfCharacter(from: .controlCharacters) == nil)
        try probe(browser, target: target)
        print("PASS: browser URLs, session isolation, throttling, CLI launch, tmux and cleanup")
    }

    // Run the generated command in a disposable local PTY with stub CLIs.
    // Shadow every browser executable so no test can visit a website.
    private static func probe(_ browser: AgentBrowser, target: String) throws {
        let files = FileManager.default
        let folder = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
            .appendingPathComponent("browser test \(UUID().uuidString)")
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: folder) }
        func executable(_ name: String, _ script: String) throws {
            let url = folder.appendingPathComponent(name)
            try ("#!/bin/sh\nset -e\n" + script + "\n").write(to: url, atomically: true, encoding: .utf8)
            try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        }
        try executable("xdg-open", "exit 71")
        try executable("open", "exit 72")
        try executable("tmux", #"printf "%s" "$MODE""#)
        try executable("codex", #"""
        test "$*" = "resume --last"
        "$BROWSER" "$URL" >/dev/null 2>&1
        """#)
        try executable("claude", #"""
        test "$*" = "--continue"
        xdg-open "$URL"; open -- "$URL"
        # Model a detached browser process with no controlling terminal.
        /usr/bin/python3 -IB -c 'import os; os.setsid(); os.execlp("xdg-open", "xdg-open", os.environ["URL"])' </dev/null >/dev/null
        """#)
        func run(_ command: String, url: String, mode: String = "") throws -> String {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/bin/script")
            task.arguments = ["-q", "/dev/null", "/bin/sh", "-c", browser.launchPrefix + command]
            task.environment = ["PATH": folder.path + ":/usr/bin:/bin", "TMPDIR": folder.path, "URL": url,
                                "TMUX": mode, "TMUX_PANE": "%0", "MODE": mode, "SHELL": "/bin/sh"]
            task.currentDirectoryURL = folder
            let pipe = Pipe()
            task.standardOutput = pipe
            task.standardError = pipe
            task.standardInput = FileHandle.nullDevice
            try task.run()
            let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            task.waitUntilExit()
            let remaining = try files.contentsOfDirectory(atPath: folder.path)
            precondition(!remaining.contains { $0.hasPrefix("kaku.") })
            return output
        }
        let osc = "\u{1b}]\(AgentBrowser.osc);\(browser.id);\(target)\u{7}"
        let direct = try run("codex resume --last", url: target)
        precondition(direct.contains(osc), direct.debugDescription)
        let both = try run("claude --continue", url: target)
        precondition(both.contains(osc + osc + osc), both.debugDescription)
        let passthrough = try run("codex resume --last", url: target, mode: "on")
        precondition(passthrough.contains("\u{1b}Ptmux;\u{1b}" + osc + "\u{1b}\\"))
        let plain = try run("codex resume --last", url: target, mode: "off")
        precondition(plain.contains(target) && !plain.contains(osc))
        for bad in ["file:///tmp/local", target + "\u{7}", target + "\r\n"] {
            let rejected = try run("codex resume --last", url: bad)
            precondition(!rejected.contains(browser.id))
        }
    }
}

// Added only to the disposable simulator bundle by prepare-simulator.sh.
import SwiftUI
import SwiftTerm
import UniformTypeIdentifiers

extension Workspace {
    @MainActor func smoke() async {
        let env = ProcessInfo.processInfo.environment
        guard let url = env["TS_CONTROL_URL"], url.hasPrefix("http://127.0.0.1:"),
              let sink = env["PREVIEW_SINK"], sink.hasPrefix("http://127.0.0.1:"),
              let address = env["FIXTURE_IP"], let fingerprint = env["FIXTURE_KEY"],
              let port = Int(env["MUX_PORT"] ?? ""), let muxPin = env["MUX_KEY"],
              let passwordPort = Int(env["PASSWORD_PORT"] ?? ""), let passwordPin = env["PASSWORD_PIN"] else { return }
        let store = ServerStore()
        let direct = Destination(host: "127.0.0.1", port: passwordPort, user: "tester", peer: nil, tmux: "")
        func mark(_ s: String) {
            try? s.write(to: URL.documentsDirectory.appendingPathComponent("result.txt"), atomically: true, encoding: .utf8)
        }
        func pause(_ ms: UInt64) async { try? await Task.sleep(for: .milliseconds(ms)) }
        func shot(_ name: String) async {
            await pause(850)
            mark(name)
            await pause(2450)
        }
        func waitFor(_ check: () -> Bool) async -> Bool {
            for _ in 0..<130 {
                if check() { return true }
                await pause(150)
            }
            return false
        }
        func screen(_ term: TerminalView) -> String {
            let grid = term.getTerminal()
            return (0..<grid.rows).map { row in
                grid.getLine(row: row)?.translateToString(trimRight: true, skipNullCellsFollowingWide: true) ?? ""
            }.joined(separator: "\n")
        }
        func matchesTheme(_ view: TerminalView) -> Bool {
            view.nativeBackgroundColor.isEqual(UIColor(theme.base))
                && view.nativeForegroundColor.isEqual(UIColor(theme.text))
        }
        func connectedToFixture() -> Bool {
            status == "Running" && peers.contains { $0.ip == address }
        }
        if env["CHECK_AUTO_CONNECT"] == "off" {
            await pause(900)
            guard !autoConnectTailscale, status == "Off", login == nil, peers.isEmpty, saved.isEmpty else {
                mark("Disabled auto-connect failed " + status); return
            }
            startNode()
            guard await waitFor(connectedToFixture) else { mark("Manual Tailscale connect failed " + status); return }
            autoConnectTailscale = true
            stopNode()
            guard await waitFor({ self.status == "Off" }) else { mark("Manual disconnect failed"); return }
            foregroundChanged(false)
            foregroundChanged(true)
            await pause(500)
            guard status == "Off" else { mark("Disconnect on foreground failed"); return }
            mark("DISABLED")
            return
        }
        if env["CHECK_AUTO_CONNECT"] == "on" {
            guard autoConnectTailscale, await waitFor(connectedToFixture), sessions.isEmpty else {
                mark("Re-enabled auto-connect failed " + status); return
            }
            mark("ENABLED")
            return
        }
        if env["CHECK_APPEARANCE"] == "1" {
            await pause(750)
            guard theme.name == "Tokyo Night", !appearance.followSystem, appearance.favorites.contains("Kaku Light"),
                  appearance.light == "Kaku Light", matchesTheme(console),
                  settings.layout == .custom, settings.custom.first == "^R", settings.snippets.isEmpty,
                  snippets.count == 2, snippets.last?.text == "echo test", snippets.last?.pinned == true,
                  snippets.first?.text == "if true; then\n\techo 测试\nfi", snippets.first?.pinned == false,
                  spaces.count == 1, spaces[0].members.count == 2, spaces[0].panes.ids.count == 2
            else { mark("Restored appearance failed " + theme.name); return }
            guard autoConnectTailscale, await waitFor(connectedToFixture), sessions.isEmpty else {
                mark("Saved Tailscale login failed " + status); return
            }
            guard saved.count == 3, let host = saved.first(where: { $0.sameTarget(as: direct) }),
                  let tail = saved.first(where: { $0.peer?.ip == address }), host.pin.hasSuffix(passwordPin),
                  tail.pin.hasSuffix(fingerprint), saved.contains(where: { $0.tmux == "project" && $0.pin.hasSuffix(muxPin) })
            else { mark("Saved server reload failed"); return }
            // Retyping a saved host and picking a Tailscale row must both check
            // the saved pin before auth, without another verification prompt.
            connect(direct, password: "test-only")
            guard let shell = active, shell.destination.pin == host.pin, await waitFor({ shell.phase == .connected }),
                  saved.count == 3, saved.first?.id == host.id else { mark("Saved direct sign-in failed"); return }
            close(shell)
            connect(tail)
            guard let remote = active, await waitFor({ remote.phase == .connected }),
                  saved.count == 3, saved.first?.id == tail.id else { mark("Saved tailnet sign-in failed"); return }
            forget(tail)
            guard saved.count == 2, remote.phase == .connected else { mark("Forget open server failed"); return }
            close(remote)
            for server in saved { forget(server) }
            guard saved.isEmpty, (try? store.load())?.isEmpty == true else { mark("Forget all servers failed"); return }
            autoConnectTailscale = false
            await pause(650)
            guard connectedToFixture() else { mark("Switch interrupted the connection"); return }
            mark("RESTORED")
            return
        }
        mark("Launch")
        let invalidSymbols = SettingsIcon.allCases.filter {
            $0.rawValue.hasSuffix(".fill") || UIImage(systemName: $0.rawValue) == nil
        }
        guard invalidSymbols.isEmpty else { mark("Settings icons failed " + String(describing: invalidSymbols)); return }
        await pause(900)
        guard status == "Off", autoConnectTailscale, login == nil else { mark("Fresh launch failed"); return }
        guard let scene = console.window?.windowScene else { mark("Scene missing"); return }
        guard await console.checkRowRendering() else { mark("Row rendering failed"); return }
        let expected = scene.traitCollection.userInterfaceStyle == .light ? "Tokyo Night Day" : "Tokyo Night"
        guard theme.name == expected, matchesTheme(console), appearance.followSystem,
              appearance.dark == "Tokyo Night", appearance.light == "Tokyo Night Day",
              Theme.catalog.prefix(2).map(\.name) == ["Tokyo Night", "Tokyo Night Day"],
              Theme.catalog.count == 1005, Set(Theme.catalog.map(\.name)).count == Theme.catalog.count,
              Theme.catalog.allSatisfy({ $0.ansi.count == 16 }),
              Theme.named("Unknown preset").name == "Tokyo Night",
              checkThemePreferences() else { mark("Theme catalog or defaults failed " + theme.name); return }
        changeAppearance { $0.favorites = ["Kaku Light", "Tokyo Night"] }
        let favorites = appearance.favorites
        guard ThemePanel.Filter.saved.matches("", favorites: favorites).map(\.name) == ["Tokyo Night", "Kaku Light"],
              ThemePanel.Filter.light.matches(" KAKU ", favorites: favorites).map(\.name) == ["Kaku Light"],
              ThemePanel.Filter.dark.matches("tokyo night", favorites: favorites).contains(where: { $0.name == "Tokyo Night" }),
              ThemePanel.Filter.all.matches("not-a-real-theme", favorites: favorites).isEmpty
        else { mark("Theme filtering failed");return }
        scene.traitOverrides.userInterfaceStyle = .dark
        guard await waitFor({ self.theme.name == "Tokyo Night" && matchesTheme(self.console) })
        else { mark("Auto dark failed " + theme.name); return }
        sheet = .themes
        await shot("Themes")
        scene.traitOverrides.userInterfaceStyle = .light
        guard await waitFor({ self.theme.name == "Tokyo Night Day" && matchesTheme(self.console) })
        else { mark("Auto light failed " + theme.name); return }
        await shot("ThemesLight")
        sheet = nil
        await shot("Light")
        // SwiftUI owns the scene override while a fixed theme is active. Restore
        // the simulator's actual appearance before testing the switch back.
        scene.traitOverrides.remove(UITraitUserInterfaceStyle.self)
        guard await waitFor({ self.theme.name == expected }) else { mark("Restore system appearance failed"); return }
        let fixed = expected == "Tokyo Night" ? "Tokyo Night Day" : "Tokyo Night"
        changeAppearance { $0.choose(Theme.named(fixed)) }
        guard await waitFor({ scene.traitCollection.userInterfaceStyle == (fixed == "Tokyo Night" ? .dark : .light) }),
              !appearance.followSystem, theme.name == fixed, matchesTheme(console)
        else { mark("Fixed theme failed"); return }
        changeAppearance { $0.followSystem = true }
        guard await waitFor({ self.theme.name == expected && matchesTheme(self.console) })
        else { mark("Resume automatic theme failed " + theme.name); return }
        changeAppearance { $0.choose(Theme.named("Tokyo Night")) }
        terminal.send(txt: "echo 本地测试\r")
        terminal.send(txt: "help\r")
        await pause(500)
        guard screen(console).contains("Local commands"), screen(console).contains("本地测试") else { mark("Local failed");return }
        // Start with the keyboard dismissed even if the simulator restored
        // focus to the console. The second pass explicitly focuses it.
        if console.isFirstResponder { _ = console.resignFirstResponder() }
        guard let receiver = shortcutReceiver, await waitFor({ receiver.isFirstResponder }) else {
            mark("Initial shortcut focus failed");return
        }
        await shot("Local")
        // Exercise UIKit's responder chain without typing into the shell.
        func shortcut(_ key: String, from responder: UIResponder) -> Bool {
            guard responder.isFirstResponder, let command = responder.keyCommands?.first(where: {
                $0.input == key && $0.modifierFlags == .command
            }), let action = command.action, responder.canPerformAction(action, withSender: command) else { return false }
            return UIApplication.shared.sendAction(action, to: nil, from: command, for: nil)
        }
        let normalSize = settings.fontSize
        guard HardwareShortcuts.isLocal("f", modifiers: .command, in: self),
              HardwareShortcuts.isLocal("P", modifiers: [.command, .shift], in: self),
              !HardwareShortcuts.isLocal("l", modifiers: .command, in: self),
              !HardwareShortcuts.isLocal("f", modifiers: .control, in: self),
              !HardwareShortcuts.isLocal("c", modifiers: .control, in: self),
              !HardwareShortcuts.isLocal("o", modifiers: [.command, .alternate], in: self) else {
            mark("Shortcut routing failed");return
        }
        guard shortcut("=", from: receiver), settings.fontSize == normalSize + 1,
              shortcut("0", from: receiver), settings.fontSize == normalSize else { mark("Keyboard focus failed");return }
        guard console.becomeFirstResponder() else { mark("Snippet keyboard setup failed"); return }
        show(.snippets)
        await pause(750)
        guard !console.isFirstResponder else { mark("Snippet keyboard dismissal failed"); return }
        sheet = nil
        guard await waitFor({ self.console.isFirstResponder }) else { mark("Snippet keyboard restore failed"); return }
        console.feed(text: "\u{1b}[>31u")
        guard !console.getTerminal().keyboardEnhancementFlags.isEmpty,
              console.becomeFirstResponder(), shortcut("f", from: console), searching else {
            mark("Focused terminal keyboard shortcut failed");return
        }
        console.feed(text: "\u{1b}[<u")
        stopSearch()
        guard await waitFor({ receiver.isFirstResponder }) else { mark("Shortcut focus restoration failed");return }
        await pause(500)
        var find = FindState(query: "LOCAL COMMANDS", exactCase: true)
        find.search(in: console)
        guard find.message == "No matches" else { mark("Case matching failed"); return }
        find.exactCase = false
        find.regex = true
        find.query = "local\\s+commands"
        find.search(in: console, restart: true)
        guard find.message == "1/1", console.getSelection() == "Local commands" else { mark("Search failed " + find.message);return }
        find.query = "["
        find.search(in: console, restart: true)
        guard find.message == "Invalid regex",
              TerminalPreferences().layout.keys.starts(with: ["Esc", "^C", "^D"]),
              TerminalPreferences.KeyLayout.shell.keys.contains("^D"),
              TerminalPreferences.bytes(for: "^D", applicationCursor: false) == [4],
              TerminalPreferences.bytes(for: "^B", applicationCursor: false) == [2],
              TerminalPreferences.bytes(for: "↑", applicationCursor: true) == [27,79,65],
              TerminalPreferences.bytes(for: "⇧Tab", applicationCursor: false) == [27,91,90],
              let path = TerminalReference.file(in: "错误 src/组件.swift:42:3", at: 8),
              path.value == "src/组件.swift", path.line == 42, path.column == 3,
              TerminalReference.file(in: "File \"Sources/My App.swift\", line 17", at: 10)?.line == 17,
              TerminalReference.file(in: "Open `Report 2026.HTML`", at: 10)?.value == "Report 2026.HTML",
              TerminalReference.file(in: "See dist/summary.htm.", at: 8)?.value == "dist/summary.htm",
              TerminalReference.file(in: "01.md#L3C5", at: 6)?.column == 5,
              TerminalReference.file(in: "draft.html-backup", at: 3) == nil,
              TerminalReference.web("https://example.org/test")?.url?.host == "example.org",
              TerminalReference.web("file:///path/to/key") == nil, TerminalReference.web("https://user@host") == nil
        else { mark("References or key sequences failed"); return }
        settings.layout = .custom
        settings.custom = ["^R"] + TerminalPreferences.KeyLayout.shell.keys
        settings.snippets = [.init(label: "Test", text: "echo test")]
        loadSnippets()
        let code = CodeSnippet(label: "Example", text: "if true; then\r\n\techo 测试\nfi", pinned: false)
        do { try saveSnippet(code) }
        catch { mark("Snippet save failed"); return }
        guard settings.snippets.isEmpty, snippets.last?.label == "Test", snippets.first == code.normalized,
              (try? insertSnippet(code)) == nil else { mark("Snippet migration or local paste failed"); return }
        let localCode = CodeSnippet(label: "Local test", text: "echo snippet-typed")
        guard (try? insertSnippet(localCode)) != nil,
              screen(console).contains("echo snippet-typed"),
              screen(console).components(separatedBy: "snippet-typed").count == 2
        else { mark("Snippet was not inserted at the local prompt"); return }
        terminal.send(data: [3])
        TerminalCommand.settings.perform(in: self)
        await shot("Settings")
        changeAppearance { $0.choose(Theme.named("Tokyo Night Day")) }
        await shot("SettingsLight")
        changeAppearance { $0.choose(Theme.named("Tokyo Night")) }
        TerminalCommand.palette.perform(in: self)
        await shot("Palette")
        sheet = nil
        await pause(600)
        for (password, remember) in [("invalid", true), ("test-only", false), ("test-only", true)] {
            connect(direct, password: password, remember: remember)
            guard let tab = active, await waitFor({ tab.phase == .verify }), tab.fingerprint.hasSuffix(passwordPin),
                  saved.isEmpty else { mark("Premature server save failed"); return }
            verify(tab, allow: true)
            let valid = password == "test-only"
            guard await waitFor({ tab.phase == (valid ? .connected : .closed) }),
                  saved.count == (valid && remember ? 1 : 0), (try? store.load()) == saved
            else { mark("Save after direct login failed"); return }
            close(tab)
        }
        mark("SSH password sign-in, opt-out and rejected login OK")
        sheet = .network
        await shot("TailscaleOff")
        // Preview sign-in without opening a browser or joining an external tailnet.
        status = "NeedsLogin"
        login = URL(string: "https://example.invalid/sign-in")
        await shot("TailscaleLogin")
        login = nil
        status = "Off"
        startNode()
        guard await waitFor({ self.peers.contains { $0.ip == address } }),
              let peer = peers.first(where: { $0.ip == address }) else { mark("Peer missing " + status);return }
        // Repeating a healthy Tailscale snapshot must not rebuild open menus.
        var refreshes = 0
        let observation = objectWillChange.sink { refreshes += 1 }
        updateNetwork(status: status, peers: peers, login: login?.absoluteString)
        observation.cancel()
        guard refreshes == 0 else { mark("Repeated Tailscale snapshot refreshed the workspace"); return }
        await shot("Tailscale")
        sheet = .ssh(peer)
        await shot("SSH")
        connect(Destination(host: address, port: 2222, user: "tester", peer: peer, tmux: ""))
        guard let first = active, await waitFor({ first.phase == .verify }),
              first.fingerprint.hasSuffix(fingerprint) else { mark("Host key failed"); return }
        verify(first, allow: true)
        guard await waitFor({ first.phase == .connected && screen(first.terminal).contains("Remote terminal ready") }) else {
            mark("SSH failed " + first.message);return
        }
        guard saved.count == 2, saved.first?.peer?.ip == address, saved.first?.pin.hasSuffix(fingerprint) == true,
              saved.last?.sameTarget(as: direct) == true else { mark("Tailnet persistence failed"); return }
        do {
            try await checkSFTP(first)
            mark("SFTP OK")
            let project = "/home/tester/project"
            let source = project + "/Build.swift"
            let notes = try await file("create", on: first, path: project, name: "Release.md",
                                       data: Data(DocumentFixtures.markdown.utf8))
            let page = DocumentFixtures.html.replacingOccurrences(of: "</head>", with: """
                <link rel="stylesheet" href="\(sink)/stylesheet">
                <meta http-equiv="refresh" content="0;url=\(sink)/refresh">
                <script src="\(sink)/script"></script>
                <style>article { background-image: url('\(sink)/background') }</style>
                </head>
                """).replacingOccurrences(of: "</body>", with: """
                <img hidden src="\(sink)/image">
                <iframe hidden src="\(sink)/frame"></iframe>
                </body>
                """)
            let report = try await file("create", on: first, path: project, name: "报告 v2.HTML", data: Data(page.utf8))
            // Exercise the same grid coordinates the tap recognizer sends. The
            // path spans a soft wrap and follows two double-width characters.
            let grid = first.terminal.getTerminal()
            first.terminal.feed(text: "\r\nhttps://example.org/test")
            let web = grid.getCursorLocation()
            settings.openLinks = false
            guard first.terminal.handleContentTap?(web.x - 1, web.y) == false, sheet == nil else {
                mark("Disabled links failed");return
            }
            settings.openLinks = true
            guard first.terminal.handleContentTap?(web.x - 1, web.y) == true, case let .reference(link) = sheet,
                  link.url?.host == "example.org", link.tab === first else { mark("Terminal URL failed");return }
            sheet = nil
            guard let surface = first.terminal as? KakuTerminal else { mark("Missing terminal"); return }
            let target = "https://example.org/reviews/482.html?file=Sources%2FSession.swift&view=diff#L8"
            surface.feed(text: "\u{1b}[?1000h\u{1b}[?1006h\r\n文档 \(target)")
            let wrapped = grid.getCursorLocation()
            guard surface.reportsMousePress, surface.handleContentTap?(wrapped.x - 1, wrapped.y) == true,
                  case let .reference(wrappedLink) = sheet, wrappedLink.url?.absoluteString == target
            else { mark("Wrapped TUI URL failed"); return }
            sheet = nil
            surface.feed(text: "\r\n\(source):8:12")
            let control = grid.getCursorLocation()
            guard surface.handleContentTap?(control.x - 1, control.y) == false, sheet == nil
            else { mark("TUI file click failed: ordinary path intercepted"); return }
            // A URL near the right edge and a file on the next line have
            // separate destinations. The same text with a soft wrap is one URL.
            let base = "https://example.org/"
            let nearEdge = base + String(repeating: "a", count: max(0, grid.cols - base.count - 3))
            surface.feed(text: "\r\n\(nearEdge)\r\nReport.html")
            let next = grid.getCursorLocation()
            guard surface.handleContentTap?(2, next.y - 1) == true, case let .reference(previous) = sheet,
                  previous.url?.absoluteString == nearEdge
            else { mark("Hard newline URL boundary failed"); return }
            sheet = nil
            guard surface.handleContentTap?(2, next.y) == true, case let .preview(_, separate) = sheet,
                  separate.value == "Report.html"
            else { mark("File after URL failed"); return }
            sheet = nil
            let single = nearEdge + "xx/Report.html"
            surface.feed(text: "\r\n\(single)")
            let end = grid.getCursorLocation()
            guard surface.handleContentTap?(end.x - 1, end.y) == true, case let .reference(continued) = sheet,
                  continued.url?.absoluteString == single
            else { mark("Soft wrap URL boundary failed"); return }
            sheet = nil
            surface.feed(text: "\r\n[Report](</work/报告 v2.HTML>)")
            guard surface.handleContentTap?(3, grid.getCursorLocation().y) == true,
                  case let .preview(_, inline) = sheet, inline.sftpPath == report.path
            else { mark("Inline HTML link failed"); return }
            sheet = nil
            surface.feed(text: "\r\n\u{1b}]8;;file://unknown.example/work/Release.md\u{7}fake.html\u{1b}]8;;\u{7}")
            guard surface.handleContentTap?(3, grid.getCursorLocation().y) == false, sheet == nil
            else { mark("Foreign file label opened"); return }
            let lead = String(repeating: " ", count: max(0, grid.cols - 16))
            surface.feed(text: "\r\n\(lead)生成 '/work/报告 v2.HTML'#L4")
            let document = grid.getCursorLocation()
            settings.openLinks = false
            guard surface.handleContentTap?(document.x - 1, document.y) == false, sheet == nil
            else { mark("Disabled file link failed"); return }
            settings.openLinks = true
            guard surface.handleContentTap?(document.x - 1, document.y) == true,
                  case let .preview(owner, item) = sheet, owner === first,
                  item.sftpPath == report.path, item.value == "/work/报告 v2.HTML", item.line == 4
            else { mark("Wrapped HTML preview failed"); return }
            await shot("HTML")
            sheet = nil
            surface.feed(text: "\r\n\u{1b}]8;;file:///work/Release.md\u{7}Release notes\u{1b}]8;;\u{7}")
            let label = grid.getCursorLocation()
            guard surface.handleContentTap?(label.x - 2, label.y) == true,
                  case let .preview(tab, note) = sheet, tab === first, note.sftpPath == notes.path
            else { mark("Named Markdown preview failed"); return }
            await shot("Markdown")
            sheet = nil
            surface.feed(text: "\u{1b}[?1000l\u{1b}[?1006l")
            let browser = AgentBrowser()
            let request = Data("\u{1b}]\(AgentBrowser.osc);\(browser.id);\(target)\u{7}".utf8)
            surface.feedHost(request)
            guard sheet == nil else { mark("Unrequested browser prompt"); return }
            first.browser = browser
            select(nil)
            surface.feedHost(request)
            guard sheet == nil, active == nil else { mark("Inactive browser prompt"); return }
            select(first)
            foregroundChanged(false)
            surface.feedHost(request)
            foregroundChanged(true)
            guard sheet == nil else { mark("Background browser prompt"); return }
            surface.feedHost(request.prefix(17))
            surface.feedHost(request.dropFirst(17))
            guard case let .reference(requested) = sheet, requested.url?.absoluteString == target,
                  requested.tab === first else { mark("SSH browser request failed"); return }
            await shot("Link")
            sheet = nil
            settings.openLinks = false
            surface.feedHost(request)
            guard sheet == nil, first.browser == nil else { mark("Disabled browser forwarding failed"); return }
            settings.openLinks = true
            let indent = String(repeating: " ", count: max(0, grid.cols - 16))
            first.terminal.feed(text: "\r\u{1b}[2K\(indent)错误 \(source):8:12")
            let hit = grid.getCursorLocation()
            guard first.terminal.handleContentTap?(hit.x - 1, hit.y) == true, case let .reference(reference) = sheet,
                  reference.value == source, reference.tab === first, reference.line == 8, reference.column == 12
            else { mark("Wrapped file reference failed");return }
            first.terminal.feed(text: "\r\n$ ")
            sheet = .files(first, project)
            await shot("Files")
            sheet = .preview(first, reference)
            await shot("Preview")
            let text = Data("Update session recovery.\n".utf8)
            let stage = try StagedFile(bytes: text, name: "Release notes.txt")
            let provider = NSItemProvider()
            provider.suggestedName = stage.name
            provider.registerFileRepresentation(forTypeIdentifier: UTType.plainText.identifier, fileOptions: [], visibility: .all) { completion in
                completion(stage.url, false, nil)
                return nil
            }
            let incoming = FileImport(provider)
            await pause(150)
            let dropped = try await incoming.receive()
            guard try Data(contentsOf: dropped.url) == text else { mark("Drop staging failed");return }
            let exported = try ExportedFile(staged: dropped.url, name: stage.name)
            guard try Data(contentsOf: exported.url) == text, exported.url.lastPathComponent == stage.name else {
                mark("Export staging failed");return
            }
            sheet = .upload(UploadContext(tab: first, incoming: FileImport(provider)))
            await shot("Upload")
            sheet = nil
            await pause(550)
            let comparison = try await compare(first, folder: project, scope: .unstaged)
            guard comparison.text.contains("+    let count: Int"), !comparison.truncated else { mark("Diff failed");return }
            sheet = .diff(first)
            await shot("Diff")
            sheet = nil
            first.activity.hint = "codex"
            bell(source: first.terminal)
            guard first.activity.report?.source == .bell else { mark("Bell status failed");return }
            first.terminal.feed(text: "\u{1b}]133;D;1\u{7}")
            guard first.activity.report == nil, first.activity.hint == nil,
                  !first.activity.unread else { mark("Shell exit did not clear activity");return }
            await pause(550)
        } catch { mark("SFTP failed " + error.localizedDescription);return }
        terminal.send(txt: "echo kaku\r")
        guard await waitFor({ screen(first.terminal).contains("KAKU-SSH-OK") }) else { mark("Shell failed"); return }
        send(source: terminal, data: TerminalPreferences.bytes(for: "^D", applicationCursor: true)[...])
        do {
            guard (try? insertSnippet(code)) == nil, let shortcut = snippets.last else {
                mark("Unbracketed snippet accepted"); return
            }
            control = true
            try insertSnippet(shortcut)
        } catch { mark("Shortcut insert failed"); return }
        first.draft = "检查测试\n第二行"
        guard !insert(first.draft, into: first),
              !insert("\u{1b}[201~\n", into: first),
              insertAgent(AgentInput.codex.commands[1], into: first),
              insertAgent(AgentInput.claude.commands[2], into: first),
              await waitFor({ screen(first.terminal).contains("CLI shortcuts received") && first.terminal.getTerminal().bracketedPasteMode }) else { mark("CLI input failed");return }
        adjustFont(1)
        settings.spacing = 115
        settings.face = .system
        guard first.terminal.getTerminal().bracketedPasteMode, first.terminal.font.pointSize == CGFloat(settings.fontSize),
              first.terminal.lineSpacing == 1.15 else { mark("Font update failed");return }
        adjustFont(0)
        settings.spacing = 100
        settings.face = .jetBrains
        guard first.terminal.getTerminal().bracketedPasteMode else { mark("Font reset failed");return }
        do { try insertSnippet(code) }
        catch { mark("Bracketed snippet failed"); return }
        guard insert(first.draft, into: first), insert("/diff", into: first),
              await waitFor({ screen(first.terminal).contains("Draft received") }) else { mark("Agent input failed");return }
        mark("Agent input OK")
        first.browser = AgentBrowser()
        let draft = first.draft
        first.draft = "codex"
        guard insertAgent(first.draft, into: first, draft: true), first.draft.isEmpty,
              insertAgent("/diff", into: first), insertAgent("codex resume --last", into: first)
        else { mark("Browser launch insertion failed"); return }
        terminal.send(txt: "\r")
        guard await waitFor({ self.sheet != nil }), case let .reference(link) = sheet, link.tab === first,
              link.url?.absoluteString == "https://example.org/issue/42?a=1&b=2"
        else { mark("Browser prompt over SSH failed"); return }
        sheet = nil
        first.draft = draft
        first.browser = nil
        mark("Browser forwarding over SSH OK")
        let file = URL.documentsDirectory.appendingPathComponent("disposable.key")
        let name = UUID().uuidString
        let identity: Data
        do {
            identity = try KeyStore.readFile(file)
            try FileManager.default.removeItem(at: file)
            try KeyStore.save(identity, as: name)
            defer { try? KeyStore.delete(name) }
            guard KeyStore.names().contains(name), try KeyStore.fetch(name) == identity else { mark("Keychain failed");return }
            connect(Destination(host: "127.0.0.1", port: port, user: "tester", peer: nil, tmux: "project"),
                    key: try KeyStore.fetch(name), passphrase: "disposable-fixture-only", keyAlias: name)
        } catch { mark("Key import failed " + error.localizedDescription);return }
        guard !KeyStore.names().contains(name), let second = active, second !== first, sessions.count == 2,
              await waitFor({ second.phase == .verify || second.phase == .closed }),
              second.fingerprint.hasSuffix(muxPin) else { mark("Key verification failed " + (active?.message ?? "")); return }
        verify(second, allow: true)
        guard await waitFor({ screen(second.terminal).contains("START-PID-") }),
              let line = screen(second.terminal).components(separatedBy: "\n").first(where: { $0.contains("START-PID-") }),
              let pid = Int(line.components(separatedBy: "START-PID-").last?.trimmingCharacters(in: .whitespaces) ?? ""),
              saved.count == 3, let destination = (try? store.load())?.first, destination.pin.hasSuffix(muxPin),
              destination.keySource == .keychain(name) else {
            mark("tmux startup failed " + second.message + " " + String(screen(second.terminal).prefix(180)));return
        }
        guard let metadata = try? String(contentsOf: store.file, encoding: .utf8),
              !metadata.contains("test-only"), !metadata.contains("disposable-fixture-only"),
              !metadata.contains("PRIVATE KEY"), !metadata.contains(identity.base64EncodedString()),
              !metadata.contains("START-PID") else { mark("Saved server privacy failed"); return }
        mark("Keychain and tmux OK")
        let before = second.attempt
        terminal.send(txt: "DROP")
        select(first)
        first.name = "Build Mac"
        guard !insert("ignored", into: second), first.draft == "检查测试\n第二行", second.draft.isEmpty else {
            mark("Session isolation failed"); return
        }
        guard await waitFor({ second.attempt != before && second.phase == .connected &&
                              screen(second.terminal).contains("RESUME-PID-\(pid)") }) else {
            mark("Recovery failed " + second.message + " " + String(screen(second.terminal).prefix(200)));return
        }
        terminal.send(txt: "DONE")
        control = true
        guard await waitFor({ screen(first.terminal).contains("Session intact") }),
              !screen(second.terminal).contains("Session intact"), !screen(first.terminal).contains("RESUME-PID-") else {
            mark("Isolation failed");return
        }
        guard await waitFor({ first.activity.report?.kind == "permission" }),
              control, first.activity.cwd == "/home/tester/project", first.activity.report?.progress == 40,
              first.activity.report?.title == "Review code", flagged.first === first, second.activity.report == nil
        else { mark("Agent status failed"); return }
        control = false
        guard !insertPath("/home/tester/project/Build.swift", tab: first, attempt: "expired"),
              insertPath("/home/tester/project/Build.swift", tab: first, attempt: first.attempt) else {
            mark("Path insertion failed");return
        }
        terminal.send(txt: "VERIFY")
        guard await waitFor({ screen(first.terminal).contains("Path inserted") }) else { mark("Quoted path failed");return }
        let date = first.activity.lastChange
        first.terminal.feed(text: "\u{1b}]7501;state=error:id=child\u{7}\u{1b}]9;4;2;0\u{7}")
        guard first.activity.lastChange == date, first.activity.report?.state == .blocked else { mark("Agent precedence failed");return }
        select(second)
        sheet = .activity
        await shot("Activity")
        visitActivity(first)
        guard active === first, flagged.isEmpty else { mark("Activity navigation failed");return }
        first.terminal.feed(text: "\u{1b}]7501;state=done:app=claude-code\u{7}")
        guard first.activity.report?.state == .done else { mark("Done state failed");return }
        first.terminal.feed(text: "\u{1b}]7501;state=clear\u{7}")
        first.terminal.feed(text: "\u{1b}]9;4;4;40\u{7}")
        guard first.activity.report?.state == .blocked, first.activity.report?.source == .progress else { mark("Progress failed");return }
        first.terminal.feed(text: "\u{1b}]9;4;0;0\u{7}")
        guard first.activity.report == nil else { mark("Progress clear failed");return }
        await pause(650)
        let firstID = first.attempt
        let secondID = second.attempt
        let terminals = [console, first.terminal, second.terminal]
        let contents = terminals.map(screen)
        changeAppearance { $0.followSystem = true }
        guard await waitFor({ self.theme.name == expected }) else { mark("Auto sessions failed"); return }
        scene.traitOverrides.userInterfaceStyle = .light
        guard await waitFor({ self.theme.name == "Tokyo Night Day" && terminals.allSatisfy(matchesTheme) })
        else { mark("Light sessions failed"); return }
        await shot("LightSessions")
        scene.traitOverrides.userInterfaceStyle = .dark
        guard await waitFor({ self.theme.name == "Tokyo Night" && terminals.allSatisfy(matchesTheme) })
        else { mark("Dark sessions failed"); return }
        scene.traitOverrides.remove(UITraitUserInterfaceStyle.self)
        changeAppearance { $0.choose(Theme.named("Kaku Light")) }
        changeAppearance { $0.choose(Theme.named("Pure Black")) }
        await pause(350)
        guard terminals.allSatisfy(matchesTheme), terminals.map(screen) == contents,
              first.phase == .connected, second.phase == .connected, first.attempt == firstID,
              second.attempt == secondID, first.draft == "检查测试\n第二行" else {
            let changed = terminals.indices.filter { screen(terminals[$0]) != contents[$0] }
            mark("Live theme switch failed. Screens \(changed), colors \(terminals.map(matchesTheme)), connections \(first.phase) \(second.phase)")
            return
        }
        changeAppearance { $0.choose(Theme.named("Tokyo Night")) }
        await shot("Sessions")
        first.draft = "Summarize the changes and run the tests."
        if UIDevice.current.userInterfaceIdiom == .pad {
            first.agent = .claude
            first.browser = AgentBrowser()
        }
        sheet = .agents(first)
        await shot("Agent")
        sheet = nil
        select(second)
        await shot("Connected")
        second.project = .init(folder: "~/My App's Files", command: "git status")
        guard second.project.changeDirectory == "cd -- \"$HOME\"/'My App'\\''s Files'" else { mark("Shell quoting failed");return }
        split(.right, with: first.id)
        panes = panes.resized(1, fraction: 0.45)
        await shot("Split")
        if UIDevice.current.userInterfaceIdiom == .pad {
            guard first.terminal.window != nil, second.terminal.window != nil,
                  first.terminal.bounds.width > second.terminal.bounds.width else { mark("Pane layout failed");return }
        }
        guard active === first, panes.ids == [second.id, first.id],
              !insert("not focused", into: second) else { mark("Pane focus failed");return }
        let snapshot = snapshot("Development", includeHidden: true)
        do {
            let data = String(decoding: try JSONEncoder().encode(snapshot), as: UTF8.self)
            guard snapshot.isValid, !data.contains("disposable-fixture-only"), !data.contains(first.draft),
                  !data.contains("PRIVATE KEY"), !data.contains("RESUME-PID") else { mark("Workspace privacy failed");return }
            try updateSpaces([snapshot])
        } catch { mark("Workspace write failed");return }
        sheet = .spaces
        await shot("Workspaces")
        sheet = nil
        toggleZoom(second.id)
        guard active === second && maximized else { mark("Pane zoom failed");return }
        removePane(first.id)
        split(.below, with: first.id)
        await shot("Stacked")
        guard first.terminal.window != nil, second.terminal.window != nil else { mark("Stack layout failed");return }
        guard let space = SavedSpace.load().first, space.panes == snapshot.panes else { mark("Layout persistence failed");return }
        restore(space, signIn: true)
        guard active === first, sessions.count == 2, panes == snapshot.panes, !maximized,
              first.attempt == firstID, second.attempt == secondID else { mark("Layout reuse failed");return }
        select(second)
        stopNode()
        guard sessions.count == 1, active === second, second.phase == .connected else { mark("Stop isolation failed"); return }
        close(second)
        guard sessions.isEmpty, terminal === console, screen(console).contains("本地测试") else { mark("Close failed");return }
        connect(destination, key: identity, passphrase: "disposable-fixture-only", attach: true)
        guard let last = active, await waitFor({ screen(last.terminal).contains("RESUME-PID-\(pid)") }) else {
            mark("Bookmark failed " + (active?.message ?? ""));return
        }
        guard matchesTheme(last.terminal) else { mark("New tab colors failed"); return }
        close(last)
        restore(space, signIn: true)
        guard sessions.count == 2, sessions.allSatisfy({ $0.phase == .locked }),
              let dormant = sessions.first(where: { $0.destination.tmux == "project" }),
              dormant.project == second.project, panes.ids.contains(dormant.id) else { mark("Restore login failed");return }
        connect(destination, key: identity, passphrase: "disposable-fixture-only", attach: true, existing: dormant)
        guard active === dormant, sessions.count == 2,
              await waitFor({ screen(dormant.terminal).contains("RESUME-PID-\(pid)") }) else {
            mark("Workspace reattach failed " + dormant.message);return
        }
        for tab in sessions { close(tab) }
        guard panes == .leaf(PaneTree.localID), sessions.isEmpty else { mark("Pane cleanup failed");return }
        guard saved.count == 3, saved.first?.id == destination.id, saved.first?.keySource == .imported,
              (try? store.load()) == saved else { mark("Duplicate server failed"); return }
        sheet = .ssh(nil)
        await shot("NewSession")
        sheet = .servers
        await shot("SavedServers")
        sheet = nil
        await pause(400)
        mark("PASS")
    }
}

extension Workspace {
    private func checkThemePreferences() -> Bool {
        let suite = "test.appearance." + UUID().uuidString
        guard let defaults = UserDefaults(suiteName: suite) else { return false }
        defer { defaults.removePersistentDomain(forName: suite) }
        func read(_ json: String) -> ThemePreferences {
            defaults.set(Data(json.utf8), forKey: "appearance.v1")
            return ThemePreferences.load(from: defaults)
        }
        let old = read(#"{"fixed":"Kaku Light","dark":"Dracula","light":"Kaku Light","followSystem":false,"favorites":["Kaku Dark"]}"#)
        guard !old.followSystem, old.resolve(.dark).name == "Kaku Light", old.dark == "Dracula",
              old.light == "Kaku Light", old.favorites == ["Kaku Dark"] else { return false }
        let custom = read(#"{"fixed":"Kaku Dark","dark":"Kaku Dark","light":"Kaku Light","followSystem":true,"favorites":[]}"#)
        guard custom.resolve(.dark).name == "Kaku Dark", custom.resolve(.light).name == "Kaku Light" else { return false }
        let repaired = read(#"{"fixed":"gone","dark":"Kaku Light","light":"gone","followSystem":true,"favorites":["gone","nord"]}"#)
        return repaired.resolve(.light).name == "Tokyo Night Day" && repaired.resolve(.dark).name == "Tokyo Night" &&
            repaired.fixed == "Tokyo Night" && repaired.favorites == ["nord"] && read("invalid") == ThemePreferences()
    }

    @MainActor func checkSFTP(_ tab: RemoteTab) async throws {
        var path = "/"
        for name in ["home", "tester", "project"] {
            let item = try await file("mkdir", on: tab, path: path, name: name)
            guard let value = item.path else { throw FileIssue("Missing directory") }
            path = value
        }
        _ = try await file("mkdir", on: tab, path: path, name: "Sources")
        _ = try await file("mkdir", on: tab, path: path, name: "Tests")
        let original = """
        import Foundation

        struct Build {
            let name: String
            let count: Int
            func summary() -> String {
                // Show the current test result.
                return name + " · " + String(count)
            }
        }
        """
        let remote = path + "/Build.swift"
        _ = try await file("create", on: tab, path: path, name: "Build.swift", data: Data(original.utf8))
        let opened = try await file("read", on: tab, path: remote)
        guard opened.data == Data(original.utf8), let version = opened.revision else { throw FileIssue("Read mismatch") }
        let next = Data((original + "\n").utf8)
        _ = try await file("save", on: tab, path: remote, data: next, revision: version)
        do {
            _ = try await file("save", on: tab, path: remote, data: Data(), revision: version)
            throw FileIssue("Overwrite allowed")
        } catch {
            guard error.localizedDescription.contains("changed") else { throw error }
        }
        let staged = FileManager.default.temporaryDirectory.appending(path: "kaku-transfer-" + UUID().uuidString)
        let sink = FileManager.default.temporaryDirectory.appending(path: "kaku-transfer-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: staged); try? FileManager.default.removeItem(at: sink) }
        let data = Data(repeating: 135, count: 300_000)
        try data.write(to: staged)
        var progress: Int64 = 0
        let uploaded = try await file("upload", on: tab, path: path, name: "Test Output.bin", temp: staged) { n, _ in progress = n }
        guard let location = uploaded.path, progress == Int64(data.count) else { throw FileIssue("Progress failed") }
        _ = try await file("download", on: tab, path: location, temp: sink)
        guard try Data(contentsOf: sink) == data else { throw FileIssue("Download mismatch") }
        _ = try await file("rename", on: tab, path: location, name: "Output.bin")
        let folder = try await file("list", on: tab, path: path)
        guard folder.entries?.count == 4, folder.entries?.contains(where: { $0.name == "Build.swift" && $0.regular }) == true else {
            throw FileIssue("Directory listing mismatch")
        }
        let route = FileLocations(favorites: [path], uploadFolder: path, hostRoot: path, containerRoot: "/work")
        try setLocations(route, for: tab)
        guard locations(tab).forTerminal(remote) == "/work/Build.swift",
              locations(tab).forTerminal(path + "2/test") == path + "2/test",
              remotePath("/work/Build.swift", tab: tab) == remote,
              FileLocations.load()[FileEndpoint(tab.destination)] == route,
              fileCalls.isEmpty else { throw FileIssue("Mapping or cleanup failed") }
    }
}

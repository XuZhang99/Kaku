// Only compiled into the disposable app built by Tests/ui.sh.
import SwiftUI
import SwiftTerm

// Seed only the isolated UI-test app. Relaunch without the argument to
// verify that the rows come from disk, including a missing Keychain item.
func uiTestWorkspace() -> Workspace {
    if ProcessInfo.processInfo.arguments.contains("--server-list") {
        let store = ServerStore()
        let peer = Peer(name: "build-mac", ip: "100.64.0.12", online: true)
        let entries = [
            Destination(id: "tailnet", host: peer.ip, port: 22, user: "ops", peer: peer, tmux: "", pin: "test-tail"),
            Destination(id: "tmux", host: "ci.example", port: 22, user: "dev", peer: nil, tmux: "project",
                        pin: "test-mux", keySource: .keychain("missing-test-key")),
            Destination(id: "direct", host: "dev.example", port: 2222, user: "developer", peer: nil,
                        tmux: "", pin: "test-direct")
        ]
        for server in entries { _ = try! store.record(server) }
    }
    let app = Workspace()
    if let port = ProcessInfo.processInfo.environment["KAKU_TEST_LOGIN_PORT"].flatMap(Int.init) {
        app.openSaved(Destination(host: "127.0.0.1", port: port, user: "tester", peer: nil, tmux: "", pin: "test-only"))
    }
    return app
}

struct UITestHome: View {
    var body: some View {
        if ProcessInfo.processInfo.arguments.contains("--touch-probe") {
            TouchProbe()
        } else if ProcessInfo.processInfo.arguments.contains("--link-probe") {
            LinkProbe()
        } else if ProcessInfo.processInfo.arguments.contains("--document-probe") {
            DocumentProbe()
        } else if ProcessInfo.processInfo.arguments.contains("--session-menu") {
            SessionMenuProbe()
        } else {
            TerminalHome()
        }
    }
}

// Drive the actual file editor in an isolated tab with no SSH transport.
// Only supply bytes in response to a file request. The simulator smoke suite
// separately exercises the same path through the SFTP server.
private struct DocumentProbe: View {
    @EnvironmentObject private var app: Workspace
    @StateObject private var recorder = TouchRecorder()
    private static let markdown = DocumentFixtures.markdown + String(repeating: "\n\nMore server output.", count: 50) + "\n\nEnd of report"

    var body: some View {
        TerminalHome()
            .safeAreaInset(edge: .top) {
                HStack {
                    Button("Markdown") {
                        guard let tab = app.active else { return }
                        app.show(.preview(tab, TerminalReference(value: "/project/Release.md", line: 3, tab: tab)))
                    }
                    Button("HTML") { recorder.paint("Report.html", in: app.terminal) }
                    Button("Named file") {
                        let link = "file:///project/%E6%8A%A5%E5%91%8A%20v2.HTML#L4"
                        recorder.paint("\u{1b}]8;;\(link)\u{7}View build\u{1b}]8;;\u{7}", in: app.terminal)
                    }
                    Text(recorder.bytes.isEmpty ? "No click" : "Clicked")
                }.font(.footnote)
            }
            .task {
                let tab = app.addTab(Destination(host: "dev.example", port: 22, user: "dev", peer: nil, tmux: ""))
                tab.phase = .connected
                tab.activity.cwd = "/project"
                tab.terminal.getTerminal().setCursorStyle(.steadyBlock)
                tab.terminal.terminalDelegate = recorder
                app.select(tab)
                var tick = 0
                while !Task.isCancelled {
                    if case let .preview(_, item) = app.sheet, let id = app.fileCalls.keys.first {
                        let text: String
                        let target = item.sftpPath ?? item.value
                        switch target {
                        case "/project/Release.md": text = Self.markdown
                        case "/project/Report.html", "/project/报告 v2.HTML": text = DocumentFixtures.html
                        default: text = "Unexpected path"
                        }
                        app.fileReply(FileReply(id: id, path: target, revision: "v1", error: nil, entries: nil,
                                                data: Data(text.utf8), bytes: nil, total: nil, truncated: nil),
                                      from: tab, progress: false)
                    } else if case .files = app.sheet, let id = app.fileCalls.keys.first {
                        // Plain text is valid in all three formats. Leave the path
                        // unset to exercise the actual selection in FileBrowser.
                        let data = Data("Window preview".utf8)
                        let entries = ["Notes.md", "Report.htm", "Plain.txt"].map {
                            RemoteItem(name: $0, kind: "file", size: Int64(data.count), date: 0)
                        }
                        app.fileReply(FileReply(id: id, path: nil, revision: "v1", error: nil, entries: entries,
                                                data: data, bytes: nil, total: nil, truncated: nil),
                                      from: tab, progress: false)
                    }
                    // Bursts overlap touch-down and touch-up. Include idle
                    // intervals so XCTest can settle an open native menu.
                    if app.sheet != nil, tick % 48 < 32 {
                        tab.terminal.feed(text: "Building \(tick)\r\n")
                        app.objectWillChange.send()
                    }
                    tick += 1
                    do { try await Task.sleep(for: .milliseconds(55)) } catch { return }
                }
            }
    }
}

// Keep terminal output, agent progress and Tailscale updates flowing while
// the session menu is open. No external server is involved.
private struct SessionMenuProbe: View {
    @EnvironmentObject private var app: Workspace

    var body: some View {
        TerminalHome().task {
            let count = ProcessInfo.processInfo.arguments.contains("--many-sessions") ? 14 : 1
            for index in 1...count {
                let tab = app.addTab(Destination(host: "build-\(index).example", port: 22,
                                                user: "dev", peer: nil, tmux: ""))
                tab.phase = .connected
                tab.hasLogin = true
            }
            app.select(app.sessions.first)
            var tick = 0
            while !Task.isCancelled {
                let peer = Peer(name: "build-mac", ip: "100.64.0.12", online: tick.isMultiple(of: 2))
                app.updateNetwork(status: "Running", peers: [peer], login: nil)
                if let tab = app.active {
                    tab.terminal.feed(text: "Building \(tick)\r\n")
                    tab.activity.report = ProgramStatus(state: tick.isMultiple(of: 2) ? .working : .idle, progress: tick % 100)
                }
                tick += 1
                do { try await Task.sleep(for: .milliseconds(700)) } catch { return }
            }
        }
    }
}

// Exercise the real terminal, sheet and local open action without visiting
// a website or sending a click to an actual server.
private struct LinkProbe: View {
    @EnvironmentObject private var app: Workspace
    @StateObject private var recorder = TouchRecorder()
    @State private var opened = "None"

    var body: some View {
        TerminalHome()
            .environment(\.openURL, OpenURLAction { url in
                opened = url.absoluteString
                return .handled
            })
            .safeAreaInset(edge: .top) {
                HStack {
                    Button("OSC 8") { paint("\u{1b}]8;id=7;https://example.org/review?x=1&y=2\u{1b}\\Read review\u{1b}]8;;\u{1b}\\") }
                    Button("Plain URL") { paint("http://example.org/issue/3") }
                    Button("Request") {
                        guard let tab = app.active, let browser = tab.browser else { return }
                        let link = "https://example.org/signin?redirect_uri=http%3A%2F%2Flocalhost%3A1455%2Fauth"
                        (tab.terminal as? KakuTerminal)?.feedHost(Data("\u{1b}]7502;\(browser.id);\(link)\u{7}".utf8))
                    }
                    Text(recorder.bytes.isEmpty ? "No click" : "Clicked")
                    Text(opened).lineLimit(1).accessibilityIdentifier("opened")
                }.font(.footnote)
            }
            .onAppear {
                guard app.active == nil else { return }
                let tab = app.addTab(Destination(host: "dev.example", port: 22, user: "dev", peer: nil, tmux: ""))
                tab.phase = .connected
                tab.terminal.getTerminal().setCursorStyle(.steadyBlock)
                tab.terminal.terminalDelegate = recorder
                app.select(tab)
            }
    }

    private func paint(_ line: String) {
        recorder.paint(line, in: app.terminal)
        opened = "None"
    }
}

private struct TouchProbe: View {
    @EnvironmentObject private var app: Workspace
    @StateObject private var recorder = TouchRecorder()
    @State private var result = "Ready"

    var body: some View {
        VStack {
            HStack {
                Button("Mouse") {
                    // Codex's alternate screen, motion tracking and SGR coordinates.
                    app.console.feed(text: "\u{1b}[?1049h\u{1b}[?1007l\u{1b}[?1000h\u{1b}[?1002h\u{1b}[?1003h\u{1b}[?1006h")
                    let text = String(repeating: "sample terminal output\r\n", count: max(0, app.console.getTerminal().rows - 1))
                    app.console.feed(text: text)
                    recorder.bytes.removeAll()
                }
                Button("Shell") {
                    app.console.feed(text: "\u{1b}[?1006l\u{1b}[?1003l\u{1b}[?1002l\u{1b}[?1000l\u{1b}[?1049l")
                    recorder.bytes.removeAll()
                }
                Button("Inline") {
                    app.console.feed(text: "\u{1b}[?1000h\u{1b}[?1006h")
                    recorder.bytes.removeAll()
                }
                Button("Disabled") {
                    app.console.allowMouseReporting = false
                    app.console.feed(text: "\u{1b}[?1000h\u{1b}[?1006h")
                    recorder.bytes.removeAll()
                }
                Button {
                    app.console.feed(text: (1...80).map { "Background line \($0)\r\n" }.joined())
                } label: {
                    Image(systemName: "arrow.down.to.line")
                }.accessibilityLabel("Append output")
                Button("Read") {
                    let console = app.console
                    let text = String(decoding: recorder.bytes, as: UTF8.self)
                    let selection = console.hasActiveSelection ? "selected" : "plain"
                    result = "\(selection) \(console.getTerminal().buffer.yDisp) " + text.replacingOccurrences(of: "\u{1b}", with: "ESC")
                    recorder.bytes.removeAll()
                }
                .accessibilityValue(recorder.bytes.isEmpty ? "Empty" : "Received")
            }
            HStack {
                Text(result).lineLimit(1).accessibilityIdentifier("trace")
                    .accessibilityValue(recorder.coasted ? "Coasted" : "Direct")
                Button { app.settings.haptics.toggle() } label: { Image(systemName: "waveform") }
                    .accessibilityLabel("Toggle haptics")
                    .accessibilityValue(app.settings.haptics ? "On" : "Off")
            }.frame(height: 28)
            Text(app.console.getSelection() ?? "None")
                .lineLimit(1).frame(height: 20).accessibilityIdentifier("selection")
                .accessibilityValue(recorder.impacts.isEmpty ? "None" : recorder.impacts.joined(separator: ","))
            TerminalSurface(terminal: app.console)
            TerminalInputBar()
        }
        .onChange(of: app.selectionActive) { _, active in
            // A remote TUI can repaint the status line while a user selects text.
            if active { app.console.feed(text: "\u{1b}7\u{1b}[1;1HUpdated\u{1b}8") }
        }
        .onAppear { [recorder] in
            // Record when UIKit is asked for feedback without requiring a vibration motor.
            if let terminal = app.console as? KakuTerminal {
                let feedback = terminal.selectionFeedback
                terminal.selectionFeedback = { [weak terminal, weak recorder] point in
                    let holds = terminal?.gestureRecognizers?.compactMap { $0 as? UILongPressGestureRecognizer } ?? []
                    let phase = holds.contains { $0.state == .began } ? "began" :
                        (holds.contains { $0.state == .changed } ? "changed" : "other")
                    recorder?.impacts.append(phase)
                    feedback(point)
                }
            }
            app.console.getTerminal().setCursorStyle(.steadyBlock)
            app.console.terminalDelegate = recorder
            app.console.feed(text: (1...200).map { "中文测试 Scroll line \($0)  example text\r\n" }.joined())
        }
    }
}

private final class TouchRecorder: ObservableObject, TerminalViewDelegate {
    @Published var bytes: [UInt8] = []
    @Published var impacts: [String] = []
    var coasted = false
    @MainActor func paint(_ line: String, in terminal: TerminalView) {
        _ = terminal.becomeFirstResponder()
        terminal.feed(text: "\u{1b}[?1049h\u{1b}[?1000h\u{1b}[?1002h\u{1b}[?1006h\u{1b}[2J\u{1b}[H")
        terminal.feed(text: String(repeating: line + "\r\n", count: terminal.getTerminal().rows - 1))
        bytes = []
    }
    func send(source: TerminalView, data: ArraySlice<UInt8>) {
        // Ticks after every pan has reset are from the display link.
        if data.starts(with: "\u{1b}[<6".utf8),
           source.gestureRecognizers?.compactMap({ $0 as? UIPanGestureRecognizer })
            .allSatisfy({ $0.state == .possible }) == true {
            coasted = true
        }
        bytes.append(contentsOf: data)
    }
    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {}
    func setTerminalTitle(source: TerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func scrolled(source: TerminalView, position: Double) {}
    func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {}
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
}

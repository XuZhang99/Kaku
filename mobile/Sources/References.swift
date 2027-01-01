import SwiftUI
import SwiftTerm

struct TerminalReference: Identifiable {
    let id = UUID()
    var value: String
    var url: URL?
    var line: Int?
    var column: Int?
    var tab: RemoteTab?
    // Freeze the resolved path at tap time, but keep the original spelling for
    // Copy, Share and Add to Agent draft in the file reference panel.
    var sftpPath: String?

    static func web(_ raw: String, tab: RemoteTab? = nil) -> TerminalReference? {
        guard let url = BrowserLink.url(raw) else { return nil }
        return TerminalReference(value: raw, url: url, tab: tab)
    }

    // Single quotes, double quotes and Markdown backticks can enclose a
    // filename containing spaces. Only match the same delimiter at both ends.
    private static let path = try! NSRegularExpression(
        pattern: #"(?<![\p{L}\p{N}_@:./-])(?:(["'\x60])([^\r\n]{1,1024}?)\1|((?:(?:~|\.\.?)?/|[\p{L}\p{N}_.+-]+/)[\p{L}\p{N}_.+@%/-]+|[\p{L}\p{N}_.+-]+\.[a-zA-Z][a-zA-Z0-9]{0,10}(?![\w+-])))(?:(?::|\(|#L)(\d{1,8})(?:[,:C](\d{1,8}))?\)?|, line (\d{1,8}))?"#)

    static func file(in text: String, at index: Int, tab: RemoteTab? = nil) -> TerminalReference? {
        let source = text as NSString
        guard source.length <= 16384, index >= 0, index < source.length else { return nil }
        for match in path.matches(in: text, range: NSRange(location: 0, length: source.length)) {
            guard NSLocationInRange(index, match.range) else { continue }
            func group(_ n: Int) -> String? {
                let range = match.range(at: n)
                return range.location == NSNotFound ? nil : source.substring(with: range)
            }
            guard var file = group(2) ?? group(3), file.contains("/") || file.contains("."),
                  !file.contains("://"), !file.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
            else { continue }
            let row = (group(4) ?? group(6)).flatMap(Int.init)
            if group(3) != nil, file.hasSuffix("."), DocumentKind(path: String(file.dropLast())) != nil {
                file.removeLast()
            }
            if !file.contains("/") && row == nil && file.first?.isNumber == true && DocumentKind(path: file) == nil { continue }
            return TerminalReference(value: file, line: row, column: group(5).flatMap(Int.init), tab: tab)
        }
        return nil
    }
}

extension Workspace {
    func handleTap(source: TerminalView, column: Int, row: Int) -> Bool {
        guard settings.openLinks, sheet == nil else { return false }
        let grid = source.getTerminal()
        guard (0..<grid.rows).contains(row), (0..<grid.cols).contains(column) else { return false }
        let tab = sessions.first(where: { $0.terminal === source })
        let point = Terminal.LinkLookupLocation.screen(Position(col: column, row: row))
        if let raw = grid.link(at: point, mode: .explicitAndImplicit) {
            // An OSC 8 label is arbitrary text. Only inspect its actual target.
            if BrowserLink.hasWebScheme(raw) || raw.prefix(5).lowercased() == "file:" ||
                grid.link(at: point, mode: .explicitOnly) != nil {
                return openLink(raw, tab: tab, source: source)
            }
            if raw.contains("://") { return false }
        }
        // Join soft wraps. Convert grid columns to UTF-16 only after skipping
        // the extra cell of wide characters, including CJK and emoji.
        let hit = grid.buffer.yDisp + row
        var start = hit
        while start > 0 && start > hit - 16 && grid.bufferLine(atRow: start)?.isWrapped == true { start -= 1 }
        var text = ""
        var index = 0
        for y in start...hit+16 {
            guard let line = grid.bufferLine(atRow: y), y == start || line.isWrapped else { break }
            if y == hit {
                index = text.utf16.count + line.translateToString(endCol: min(column, line.count), skipNullCellsFollowingWide: true).utf16.count
            }
            text += line.translateToString(trimRight: true, skipNullCellsFollowingWide: true)
        }
        if let target = DocumentPath.inlineTarget(in: text, at: index) {
            if openLink(target, tab: tab, source: source) { return true }
            if target.contains("://") { return false }
        }
        guard let file = TerminalReference.file(in: text, at: index, tab: tab) else { return false }
        if previewDocument(file, from: source) { return true }
        // Other file-like controls still belong to Codex, Claude Code or tmux.
        guard !source.reportsMousePress else { return false }
        focus(source)
        show(.reference(file))
        return true
    }

    private func openLink(_ raw: String, tab: RemoteTab?, source: TerminalView) -> Bool {
        if BrowserLink.hasWebScheme(raw) {
            // A rejected web address must not become a server click or a file.
            guard let link = TerminalReference.web(raw, tab: tab) else { return true }
            focus(source)
            show(.reference(link))
            return true
        }
        guard let tab else { return false }
        let hosts = [tab.destination.host, tab.destination.peer?.name].compactMap { $0 }
        guard let path = DocumentPath(link: raw, hosts: hosts) else { return false }
        return previewDocument(TerminalReference(value: path.value, line: path.line, column: path.column, tab: tab),
                               from: source)
    }

    private func previewDocument(_ file: TerminalReference, from source: TerminalView) -> Bool {
        guard let tab = file.tab, tab.phase == .connected, DocumentKind(path: file.value) != nil,
              FileLocations.valid(file.value), !file.value.hasPrefix("//"), !file.value.contains(":") else { return false }
        var remote = file
        remote.sftpPath = remotePath(file.value, tab: tab)
        focus(source)
        show(.preview(tab, remote))
        return true
    }

    func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
        guard settings.openLinks, source === terminal, sheet == nil else { return }
        _ = openLink(link, tab: active, source: source)
    }

    func requestBrowser(source: TerminalView, bytes: ArraySlice<UInt8>) {
        guard settings.openLinks, foreground, sheet == nil, closing == nil, !searching, serverError == nil,
              let tab = active, source === tab.terminal, tab.phase == .connected,
              let url = tab.browser?.request(bytes) else { return }
        show(.reference(TerminalReference(value: url.absoluteString, url: url, tab: tab)))
    }
}

struct ReferencePanel: View {
    @EnvironmentObject var app: Workspace
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    let item: TerminalReference
    @State private var localPreview: String?
    @State private var copied = false
    @State private var openFailed = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if let url = item.url {
                        Button(UIDevice.current.userInterfaceIdiom == .pad ? "Open on this iPad" : "Open on this iPhone",
                               systemImage: "safari") {
                            openURL(url) { accepted in
                                if accepted { dismiss() }
                                else { openFailed = true }
                            }
                        }
                        if openFailed {
                            Text("Couldn’t open this link. Copy the address to try another browser.")
                                .font(.footnote).foregroundStyle(app.theme.caution)
                        }
                        if item.tab != nil, BrowserLink.isLoopback(url) {
                            Text("This address points to this device. A server running on the remote host needs port forwarding.")
                                .font(.footnote).foregroundStyle(app.theme.caution)
                        } else if item.tab != nil, BrowserLink.hasLoopbackCallback(url) {
                            Text("This sign-in returns to localhost on this device. Use device-code sign-in or a tunnel to reach the remote CLI.")
                                .font(.footnote).foregroundStyle(app.theme.caution)
                        }
                    }
                    Text(item.value).font(.body.monospaced()).textSelection(.enabled)
                    if let line = item.line {
                        LabeledContent("Line", value: String(line))
                    }
                    if let col = item.column { LabeledContent("Column", value: String(col)) }
                    if item.url == nil, let tab = item.tab {
                        let remote = item.sftpPath ?? app.remotePath(item.value, tab: tab)
                        if remote != item.value {
                            Text("SSH path").foregroundStyle(.secondary)
                            Text(remote).font(.footnote.monospaced()).textSelection(.enabled)
                        }
                        Button("View or edit over SFTP", systemImage: "doc.text") {
                            var source = item
                            source.sftpPath = remote
                            app.show(.preview(tab, source))
                        }.disabled(tab.phase != .connected)
                        Button("Open containing folder", systemImage: "folder") {
                            let folder = (remote as NSString).deletingLastPathComponent
                            app.show(.files(tab, folder.isEmpty ? "~" : folder))
                        }.disabled(tab.phase != .connected)
                    } else if item.url == nil {
                        Button("Preview local file") {
                            localPreview = (try? app.localPreview(item.value)) ?? "This file isn't available in the local workspace."
                        }
                    }
                    Button(copied ? "Copied" : "Copy", systemImage: "doc.on.doc") {
                        UIPasteboard.general.string = item.value
                        copied = true
                    }
                    ShareLink(item: item.value)
                    if let tab = item.tab {
                        Button("Add to Agent draft") {
                            tab.draft += (tab.draft.isEmpty ? "" : "\n") + item.value
                            app.show(.agents(tab))
                        }
                    }
                } header: {
                    Text(item.url?.host ?? item.tab?.destination.label ?? "Local workspace").textCase(nil)
                } footer: {
                    if item.url != nil, let tab = item.tab { Text("From \(tab.destination.label) over SSH") }
                }.listRowBackground(app.theme.surface)
                if let localPreview {
                    Text(localPreview).font(.footnote.monospaced()).textSelection(.enabled).listRowBackground(app.theme.surface)
                }
            }
            .scrollContentBackground(.hidden).background(app.theme.base)
            .navigationTitle(item.url == nil ? "File reference" : "Open link")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}

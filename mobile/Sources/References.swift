import SwiftUI
import SwiftTerm

struct TerminalReference: Identifiable {
    let id = UUID()
    var value: String
    var url: URL?
    var line: Int?
    var column: Int?
    var tab: RemoteTab?

    static func web(_ raw: String, tab: RemoteTab? = nil) -> TerminalReference? {
        guard raw.utf8.count <= 4096, !raw.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              let url = URL(string: raw), let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme),
              url.host?.isEmpty == false, url.user == nil, url.password == nil else { return nil }
        return TerminalReference(value: raw, url: url, tab: tab)
    }

    private static let path = try! NSRegularExpression(
        pattern: #"(?<![\p{L}\p{N}_@:./-])(?:"([^"\r\n]{1,1024})"|'([^'\r\n]{1,1024})'|((?:(?:~|\.\.?)?/|[\p{L}\p{N}_.+-]+/)[\p{L}\p{N}_.+@%/-]+|[\p{L}\p{N}_.+-]+\.[a-zA-Z][a-zA-Z0-9]{0,10}))(?:(?::|\()(\d{1,8})(?:[,:](\d{1,8}))?\)?|, line (\d{1,8}))?"#)

    static func file(in text: String, at index: Int, tab: RemoteTab? = nil) -> TerminalReference? {
        let source = text as NSString
        guard source.length <= 16384, index >= 0, index < source.length else { return nil }
        for match in path.matches(in: text, range: NSRange(location: 0, length: source.length)) {
            guard NSLocationInRange(index, match.range) else { continue }
            func group(_ n: Int) -> String? {
                let range = match.range(at: n)
                return range.location == NSNotFound ? nil : source.substring(with: range)
            }
            guard let file = group(1) ?? group(2) ?? group(3), file.contains("/") || file.contains("."),
                  !file.contains("://"), !file.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
            else { continue }
            let row = (group(4) ?? group(6)).flatMap(Int.init)
            if !file.contains("/") && row == nil && file.first?.isNumber == true { continue }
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
        if let raw = grid.link(at: .screen(Position(col: column, row: row)), mode: .explicitAndImplicit),
           let link = TerminalReference.web(raw, tab: tab) {
            focus(source)
            show(.reference(link))
            return true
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
        guard let file = TerminalReference.file(in: text, at: index, tab: tab) else { return false }
        focus(source)
        show(.reference(file))
        return true
    }

    func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
        guard settings.openLinks, source === terminal, sheet == nil, let item = TerminalReference.web(link, tab: active) else { return }
        show(.reference(item))
    }
}

struct ReferencePanel: View {
    @EnvironmentObject var app: Workspace
    @Environment(\.dismiss) private var dismiss
    let item: TerminalReference
    @State private var localPreview: String?
    @State private var copied = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(item.value).font(.body.monospaced()).textSelection(.enabled)
                    if let line = item.line {
                        LabeledContent("Line", value: String(line))
                    }
                    if let col = item.column { LabeledContent("Column", value: String(col)) }
                    if let url = item.url {
                        Link("Open in browser", destination: url)
                    } else if let tab = item.tab {
                        let remote = app.remotePath(item.value, tab: tab)
                        if remote != item.value {
                            Text("SSH path").foregroundStyle(.secondary)
                            Text(remote).font(.footnote.monospaced()).textSelection(.enabled)
                        }
                        Button("View or edit over SFTP", systemImage: "doc.text") {
                            var source = item
                            source.value = remote
                            app.show(.preview(tab, source))
                        }.disabled(tab.phase != .connected)
                        Button("Open containing folder", systemImage: "folder") {
                            let folder = (remote as NSString).deletingLastPathComponent
                            app.show(.files(tab, folder.isEmpty ? "~" : folder))
                        }.disabled(tab.phase != .connected)
                    } else {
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
                    Text(item.url?.host ?? item.tab?.destination.label ?? "Local workspace")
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

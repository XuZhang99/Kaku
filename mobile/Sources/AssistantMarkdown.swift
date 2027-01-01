import SwiftUI

struct AssistantBlock: Identifiable, Equatable {
    let id: Int
    let language: String?
    let body: String

    var shell: Bool { ["", "sh", "shell", "bash", "zsh", "fish", "console", "terminal"].contains(language ?? "text") }
    var command: String? {
        guard shell else { return nil }
        let line = body.hasPrefix("$ ") ? String(body.dropFirst(2)) : body
        return AssistantSafety.insertable(line) ? line : nil
    }

    static func parse(_ source: String) -> [AssistantBlock] {
        var blocks: [AssistantBlock] = []
        var lines: [String] = []
        var language: String?
        var fence = ""
        func flush() {
            let text = lines.joined(separator: "\n").trimmingCharacters(in: .newlines)
            if !text.isEmpty { blocks.append(AssistantBlock(id: blocks.count, language: language, body: text)) }
            lines.removeAll(keepingCapacity: true)
        }
        let ticks = "\u{60}\u{60}\u{60}"
        for row in source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            let line = row.trimmingCharacters(in: .whitespaces)
            if language == nil, line.hasPrefix(ticks) || line.hasPrefix("~~~") {
                flush()
                fence = String(line.prefix(3))
                language = String(line.dropFirst(3).prefix(32)).trimmingCharacters(in: .whitespaces).lowercased()
            } else if language != nil, line == fence {
                flush()
                language = nil
            } else { lines.append(row) }
        }
        // An incomplete code fence is display-only.
        if language != nil { language = "text" }
        flush()
        return blocks
    }
}

struct AssistantMarkdown: View {
    @EnvironmentObject var app: Workspace
    let text: String
    let allowPlainCommand: Bool
    let review: (String) -> Void

    var body: some View {
        let blocks = AssistantBlock.parse(text)
        VStack(alignment: .leading, spacing: 12) {
            ForEach(blocks) { block in
                if let language = block.language {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(language.isEmpty ? "Code" : language).foregroundStyle(.secondary)
                            Spacer()
                            Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = block.body }
                        }.font(.footnote)
                        code(block)
                            .font(.system(.footnote, design: .monospaced))
                            .textSelection(.enabled)
                        if let command = block.command {
                            Button("Review command", systemImage: "text.insert") { review(command) }
                                .font(.subheadline.weight(.medium))
                        }
                    }.padding(12).background(app.theme.surface, in: RoundedRectangle(cornerRadius: 12))
                } else {
                    Text(inline(block.body)).textSelection(.enabled).lineSpacing(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if allowPlainCommand, blocks.count == 1, AssistantSafety.insertable(block.body) {
                        Button("Review command", systemImage: "text.insert") { review(block.body) }
                            .font(.subheadline.weight(.medium))
                    }
                }
            }
        }
    }

    private func code(_ block: AssistantBlock) -> Text {
        let lines = block.body.components(separatedBy: "\n")
        guard lines.count <= 350, block.body.utf8.count <= 32000 else { return Text(block.body) }
        var output = AttributedString()
        for (index, line) in lines.enumerated() {
            if index > 0 { output += AttributedString("\n") }
            output += Syntax.line(line, theme: app.theme, diff: ["diff", "patch"].contains(block.language ?? ""))
        }
        return Text(output)
    }

    private func inline(_ text: String) -> AttributedString {
        var output = AttributedString()
        for (index, line) in text.components(separatedBy: "\n").enumerated() {
            if index > 0 { output += AttributedString("\n") }
            let depth = line.prefix(while: { $0 == "#" }).count
            let heading = (1...6).contains(depth) && line.dropFirst(depth).first == " "
            var value = heading ? String(line.dropFirst(depth + 1)) : line
            if value.hasPrefix("- ") || value.hasPrefix("* ") { value = "• " + value.dropFirst(2) }
            if value.hasPrefix("> ") { value = "│  " + value.dropFirst(2) }
            var segment = (try? AttributedString(markdown: value, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
                ?? AttributedString(value)
            segment.link = nil
            if heading { segment.font = .headline; segment.foregroundColor = app.theme.accent }
            output += segment
        }
        return output
    }
}

struct ProposedCommand: Identifiable {
    let id = UUID()
    var text: String
    let attempt: String?
}

struct CommandReview: View {
    @EnvironmentObject var app: Workspace
    @Environment(\.dismiss) private var dismiss
    let tab: RemoteTab?
    let proposed: ProposedCommand
    @State var text: String
    @State private var failed = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(tab?.destination.label ?? "Local").font(.headline)
                    if let tab, !tab.destination.tmux.isEmpty { LabeledContent("tmux", value: tab.destination.tmux) }
                } header: { Text("Target") }.listRowBackground(app.theme.surface)
                Section {
                    TextField("Command", text: $text, axis: .vertical)
                        .font(.body.monospaced()).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .lineLimit(2...10)
                    Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = text }
                } header: { Text("Review or edit this line") } footer: {
                    Text("Check the target and every argument. This only inserts the line at the current cursor. Press Return yourself if it is safe to run.")
                }.listRowBackground(app.theme.surface)
                Section {
                    Button("Insert into terminal", systemImage: "text.insert") {
                        guard app.active === tab, tab?.attempt == proposed.attempt, AssistantSafety.insertable(text) else {
                            failed = true; return
                        }
                        if let tab {
                            guard app.insert(text, into: tab) else { failed = true; return }
                        } else { app.pasteSnippet(text) }
                        app.sheet = nil
                    }.disabled(!AssistantSafety.insertable(text) || (tab != nil && tab?.phase != .connected))
                    if failed { Text("The target changed. Return to the correct session and review again.").foregroundStyle(app.theme.caution) }
                    if !AssistantSafety.insertable(text) { Text("Only a single plain line up to 8 KB can be inserted.").font(.footnote) }
                }.listRowBackground(app.theme.surface)
            }
            .scrollContentBackground(.hidden).background(app.theme.base)
            .navigationTitle("Review command").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Cancel") { dismiss() } }
        }
    }
}

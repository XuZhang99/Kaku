import SwiftUI

enum Syntax {
    // Token colors follow the current terminal palette. The regex is fixed and
    // each invocation is limited to a single display line.
    private static let tokens = try! NSRegularExpression(pattern:
        #"(//.*|#\s.*|--\s.*)|("(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*')|\b(func|let|var|const|struct|actor|enum|class|interface|import|from|if|elif|else|for|in|case|switch|guard|while|do|break|continue|return|true|false|nil|null|None|def|fn|mut|pub|public|private|internal|static|async|await|try|catch|throw|throws|throwing|use|package|type|function|export|new|self|as|match|impl|defer|go|range|local|then|fi|done|echo|cd|git|sudo)\b|\b(0x[0-9a-fA-F]+|\d+(?:\.\d+)?)\b|\b([A-Z][a-zA-Z0-9_]*)\b"#)

    static func line(_ text: String, theme: Theme, diff: Bool = false) -> AttributedString {
        if diff {
            var result = AttributedString(text)
            let heading = text.hasPrefix("diff --git ") || text.hasPrefix("@@") || text.hasPrefix("index ")
            if heading { result.foregroundColor = theme.accent }
            else if text.hasPrefix("+") { result.foregroundColor = theme.positive }
            else if text.hasPrefix("-") { result.foregroundColor = theme.color(1) }
            return result
        }
        let ns = text as NSString
        guard ns.length <= 4096 else { return AttributedString(text) }
        let colors = [theme.text.opacity(0.60), theme.positive, theme.color(5), theme.caution, theme.color(4)]
        var result = AttributedString()
        var position = 0
        for match in tokens.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            if position < match.range.location {
                result += AttributedString(ns.substring(with: NSRange(location: position, length: match.range.location - position)))
            }
            var part = AttributedString(ns.substring(with: match.range))
            if let index = (1..<match.numberOfRanges).first(where: { match.range(at: $0).location != NSNotFound }) {
                part.foregroundColor = colors[index - 1]
            }
            result += part
            position = NSMaxRange(match.range)
        }
        if position < ns.length { result += AttributedString(ns.substring(from: position)) }
        return result
    }
}

struct SourceView: View {
    @EnvironmentObject private var app: Workspace
    let lines: [String]
    var line: Int?
    var column: Int?
    var diff = false
    @State private var jump = ""
    @State private var highlight: Int?
    @State private var numbered = true
    @FocusState private var focused: Bool

    init(_ text: String, line: Int? = nil, column: Int? = nil, diff: Bool = false) {
        self.lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        self.line = line
        self.column = column
        self.diff = diff
    }

    private func row(_ index: Int) -> some View {
        let text = lines[index]
        return HStack(alignment: .top, spacing: 10) {
            if numbered {
                Text(String(index + 1)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .frame(width: max(28, CGFloat(String(lines.count).count * 8 + 4)), alignment: .trailing)
            }
            Text(Syntax.line(text.isEmpty ? " " : text, theme: app.theme, diff: diff))
                .font(.system(size: 13, design: .monospaced))
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
        .padding(.horizontal, 8).padding(.vertical, 2)
        .background(highlight == index + 1 ? app.theme.selected :
                    diff && text.hasPrefix("+") ? app.theme.positive.opacity(0.10) :
                    diff && text.hasPrefix("-") ? app.theme.color(1).opacity(0.10) : Ink.clear)
    }

    var body: some View {
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                HStack {
                    Button { numbered.toggle() } label: { Image(systemName: "number") }.accessibilityLabel("Toggle line numbers")
                    if let highlight {
                        Text("Line \(highlight)" + (highlight == line && column != nil ? " · Col \(column ?? 1)" : ""))
                    } else { Text("\(lines.count) lines") }
                    Spacer()
                    TextField("Line", text: $jump).keyboardType(.numberPad).focused($focused)
                        .frame(width: 66).textFieldStyle(.roundedBorder)
                        .onSubmit { move(to: Int(jump), in: proxy) }
                    Button("Go") { move(to: Int(jump), in: proxy) }
                        .disabled(!(1...max(1, lines.count)).contains(Int(jump) ?? 0))
                }.font(.footnote).padding(.horizontal, 14).frame(height: 46).background(app.theme.surface)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(lines.indices, id: \.self) { index in row(index).id(index) }
                    }.padding(.vertical, 8)
                }.scrollDismissesKeyboard(.immediately)
            }
            .task {
                await Task.yield()
                if let line { move(to: line, in: proxy) }
            }
        }
        .foregroundStyle(app.theme.text)
    }

    private func move(to number: Int?, in proxy: ScrollViewProxy) {
        guard let number, (1...lines.count).contains(number) else { return }
        focused = false
        jump = ""
        highlight = number
        proxy.scrollTo(number - 1, anchor: .center)
    }
}

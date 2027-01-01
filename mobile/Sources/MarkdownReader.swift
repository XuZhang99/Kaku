import Foundation

/// Use Foundation's Markdown parser. Runs carry the block hierarchy from the
/// innermost element out. Reuse the common ancestors so e.g. bold text in a
/// table cell doesn't create another cell or another selection surface.
struct MarkdownReader {
    private var html = ""
    private var blocks = [PresentationIntent.IntentType]()
    private var closing = [String]()
    private var columns = [PresentationIntent.TableColumn]()
    private var nextColumn = 0
    private var cell = "td"

    static func render(_ source: String) throws -> String {
        let document = try AttributedString(markdown: source, options: .init(interpretedSyntax: .full))
        var page = MarkdownReader()
        for run in document.runs {
            try Task.checkCancellation()
            var text = String(document[run.range].characters)
            let path = Array((run.presentationIntent?.components ?? []).reversed())
            let common = zip(page.blocks, path).prefix { $0.identity == $1.identity }.count
            page.close(to: common)
            for block in path.dropFirst(common) {
                page.open(block, text: &text)
            }
            if case .thematicBreak = path.last?.kind { continue }
            page.html += inline(text, intent: run.inlinePresentationIntent ?? [], url: run.link, image: run.imageURL)
        }
        page.close(to: 0)
        return page.html
    }

    private mutating func close(to count: Int) {
        while blocks.count > count {
            switch blocks.removeLast().kind {
            case .tableHeaderRow, .tableRow: fillCells(to: columns.count)
            default: break
            }
            html += closing.removeLast()
        }
    }

    // Empty cells don't produce any runs. Preserve their space, including
    // leading cells, or values move under the wrong column heading.
    private mutating func fillCells(to end: Int) {
        while nextColumn < end {
            html += "<\(cell)></\(cell)>"
            nextColumn += 1
        }
    }

    private mutating func open(_ block: PresentationIntent.IntentType, text: inout String) {
        let start: String
        let end: String
        switch block.kind {
        case .paragraph: (start, end) = ("<p>", "</p>")
        case .header(let level): (start, end) = ("<h\(level)>", "</h\(level)>")
        case .codeBlock: (start, end) = ("<pre><code>", "</code></pre>")
        case .blockQuote: (start, end) = ("<blockquote>", "</blockquote>")
        case .thematicBreak: (start, end) = ("<hr>", "")
        case .unorderedList: (start, end) = ("<ul>", "</ul>")
        case .orderedList: (start, end) = ("<ol>", "</ol>")
        case .listItem(let ordinal):
            if text.hasPrefix("[ ] ") || text.hasPrefix("[x] ") || text.hasPrefix("[X] ") {
                let checked = !text.hasPrefix("[ ] ")
                text.removeFirst(4)
                start = #"<li class="task"><input type="checkbox" disabled\#(checked ? " checked" : "")>"#
            } else if case .orderedList = blocks.last?.kind {
                start = #"<li value="\#(ordinal)">"#
            } else { start = "<li>" }
            end = "</li>"
        case .table(let specs):
            columns = specs
            (start, end) = (#"<div class="table"><table>"#, "</table></div>")
        case .tableHeaderRow, .tableRow:
            cell = block.kind == .tableHeaderRow ? "th" : "td"
            nextColumn = 0
            (start, end) = ("<tr>", "</tr>")
        case .tableCell(let index):
            fillCells(to: index)
            nextColumn = index + 1
            let alignment = columns.indices.contains(index) ? columns[index].alignment : .left
            let style = alignment == .right ? "right" : alignment == .center ? "center" : "left"
            (start, end) = (#"<\#(cell) style="text-align:\#(style)">"#, "</\(cell)>")
        @unknown default: (start, end) = ("", "")
        }
        html += start
        blocks.append(block)
        closing.append(end)
    }

    private static func inline(_ text: String, intent: InlinePresentationIntent, url: URL?, image: URL?) -> String {
        if intent.contains(.lineBreak) { return "<br>" }
        if intent.contains(.inlineHTML), ["<br>", "<br/>", "<br />"].contains(text.lowercased()) { return "<br>" }
        var result = escape(text)
        if image != nil {
            // Keep the alt text. Do not fetch images from the network or SSH.
            return result == "\u{fffc}" ? "" : result
        }
        if intent.contains(.code) { result = "<code>\(result)</code>" }
        if intent.contains(.stronglyEmphasized) { result = "<strong>\(result)</strong>" }
        if intent.contains(.emphasized) { result = "<em>\(result)</em>" }
        if intent.contains(.strikethrough) { result = "<del>\(result)</del>" }
        if let href = url?.absoluteString, BrowserLink.url(href) != nil {
            result = #"<a href="\#(escape(href))">\#(result)</a>"#
        }
        return result
    }

    // Raw HTML in Markdown, code samples and link attributes are all data.
    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}

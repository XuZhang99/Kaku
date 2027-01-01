import Foundation

enum DocumentKind {
    case markdown, html

    init?(path: String) {
        guard !path.hasSuffix("/") else { return nil }
        switch (path as NSString).pathExtension.lowercased() {
        case "md", "markdown", "mdown", "mkd": self = .markdown
        case "html", "htm": self = .html
        default: return nil
        }
    }
}

/// The destination of a terminal hyperlink can differ from its label. Treat a
/// file URI only as an SFTP path on the tab that printed it, never a local URL.
struct DocumentPath {
    let value: String
    let line: Int?
    let column: Int?

    private static let location = try! NSRegularExpression(pattern: #"(?::|#L)([0-9]{1,8})(?:[:,C]([0-9]{1,8}))?$"#)
    private static let markdownLink = try! NSRegularExpression(
        pattern: #"\[[^\[\]\r\n]{1,512}\]\((?:<([^<>\r\n]{1,4096})>|([^\s()<>]{1,4096}))\)"#)

    // Some terminal renderers leave [title](path) in the output instead of
    // emitting OSC 8. Resolve the entire link, including taps on its title.
    static func inlineTarget(in text: String, at index: Int) -> String? {
        let source = text as NSString
        guard source.length <= 16384, index >= 0, index < source.length, text.contains("](") else { return nil }
        for match in markdownLink.matches(in: text, range: NSRange(location: 0, length: source.length)) {
            guard NSLocationInRange(index, match.range) else { continue }
            return source.substring(with: match.range(at: match.range(at: 1).location == NSNotFound ? 2 : 1))
        }
        return nil
    }

    init?(link: String, hosts: [String]) {
        guard link.utf8.count <= 4096, !link.hasPrefix("//"),
              link.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        let raw = link as NSString
        let suffix = Self.location.firstMatch(in: link, range: NSRange(location: 0, length: raw.length))
        let target = suffix.map { raw.substring(to: $0.range.location) } ?? link
        guard let parts = URLComponents(string: target), parts.user == nil, parts.password == nil,
              parts.port == nil, parts.query == nil,
              let path = parts.percentEncodedPath.removingPercentEncoding else { return nil }
        if let scheme = parts.scheme {
            guard scheme.lowercased() == "file", path.hasPrefix("/") else { return nil }
            if let host = parts.host, !host.isEmpty, host.lowercased() != "localhost",
               !hosts.contains(where: { $0.caseInsensitiveCompare(host) == .orderedSame }) { return nil }
        } else if parts.host != nil { return nil }
        guard DocumentKind(path: path) != nil, !path.hasPrefix("//"), !path.contains("\\"),
              !path.contains(":"), ProgramStatus.clean(path, maxLength: 4096) == path else { return nil }
        value = path
        line = suffix.flatMap { Int(raw.substring(with: $0.range(at: 1))) }
        column = suffix.flatMap { $0.range(at: 2).location == NSNotFound ? nil : Int(raw.substring(with: $0.range(at: 2))) }
    }
}

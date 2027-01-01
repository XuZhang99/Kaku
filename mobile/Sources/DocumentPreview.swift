import SwiftUI
import WebKit

extension DocumentKind {
    // Parsing a large document must not block terminal input on the main actor.
    func page(_ text: String, theme: Theme) async throws -> String {
        let content: String
        switch self {
        case .markdown:
            content = "<style>\(Self.styles(theme))</style><body>\(try MarkdownReader.render(text))</body>"
        case .html:
            // Preserve the author's inline layout and color scheme. Establish
            // the policy before any bytes supplied by the remote file.
            content = text
        }
        return """
        <!doctype html>
        <meta charset="utf-8">
        <meta http-equiv="X-DNS-Prefetch-Control" content="off">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data:; font-src data:; base-uri 'none'; form-action 'none'">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        \(content)
        """
    }

    private static func styles(_ theme: Theme) -> String {
        func hex(_ value: Int) -> String { String(format: "#%06x", value & 0xffffff) }
        return """
        :root { color-scheme: \(theme.dark ? "dark" : "light"); --accent: \(hex(theme.tint));
          --panel: \(hex(theme.panel)); --line: \(hex(theme.fg))36; }
        body { color: color-mix(in srgb, \(hex(theme.fg)) 45%, \(theme.dark ? "#fff" : "#000"));
          background: \(hex(theme.bg)); font: -apple-system-body;
          max-width: 44em; margin: auto; padding: 1.2em 5% 3em; line-height: 1.55;
          overflow-wrap: anywhere; -webkit-text-size-adjust: 100%; caret-color: transparent; }
        body:has(pre, .table) { max-width: 56em; }
        body > p, body > blockquote, body > ul, body > ol { max-width: 44em; }
        h1,h2,h3,h4,h5,h6 { line-height: 1.25; margin: 1.25em 0 .45em; font-weight: 650; }
        h1 { font-size: 1.75em; letter-spacing: -.025em; } h2 { font-size: 1.35em; }
        h3 { font-size: 1.13em; } h4,h5,h6 { font-size: 1em; }
        body > :first-child { margin-top: 0; }
        p,ul,ol,blockquote,pre,.table { margin: 0 0 1em; }
        a { color: var(--accent); text-underline-offset: .16em; }
        hr { border: 0; border-top: 1px solid var(--line); margin: 1.5em 0; }
        ul,ol { padding-inline-start: 1.45em; }
        li { margin: .32em 0; } li > *, blockquote > * { margin-bottom: 0; }
        li::marker { color: var(--accent); }
        .task { list-style: none; position: relative; }
        .task input { position: absolute; left: -1.43em; top: .3em; width: 1em; height: 1em;
          margin: 0; font-size: inherit; accent-color: var(--accent); opacity: 1; }
        blockquote { border-inline-start: 3px solid var(--accent); padding-inline-start: .9em; }
        code { color: \(hex(theme.fg)); font: .9em ui-monospace, monospace;
          background: var(--panel); border-radius: .3em; padding: .12em .26em; }
        pre,.table { overflow-x: auto; border-radius: .6em; }
        pre { padding: .9em; line-height: 1.4; background: var(--panel); tab-size: 4; }
        pre code { padding: 0; }
        .table { border: 1px solid var(--line); }
        table { border-collapse: collapse; width: 100%; font-size: .92em; overflow-wrap: normal; }
        th,td { padding: .5em .75em; vertical-align: top; }
        th { background: var(--panel); } tr + tr { border-top: 1px solid var(--line); }
        """
    }
}

struct DocumentPreview: View {
    let kind: DocumentKind
    let text: String
    let theme: Theme
    let open: (URL) -> Void
    @State private var page: String?
    @State private var rules: WKContentRuleList?
    @State private var failed = false

    // Compile the same data-independent resource policy once, before any
    // remote HTML is loaded. Only the injected document and embedded data
    // can load. Never provide a file URL or resolve siblings over SFTP.
    @MainActor private static let offline = Task<WKContentRuleList, Error> {
        let json = """
        [
          {"trigger":{"url-filter":".*"},"action":{"type":"block"}},
          {"trigger":{"url-filter":"^about:blank"},"action":{"type":"ignore-previous-rules"}},
          {"trigger":{"url-filter":"^data:"},"action":{"type":"ignore-previous-rules"}}
        ]
        """
        guard let rules = try await WKContentRuleListStore.default()?.compileContentRuleList(
            forIdentifier: "KakuStaticPreview", encodedContentRuleList: json)
        else { throw FileIssue("Offline preview is unavailable.") }
        return rules
    }

    var body: some View {
        ZStack {
            if failed {
                ContentUnavailableView("Preview unavailable", systemImage: "doc.text",
                                       description: Text("Choose Source to read this file."))
            } else if let page {
                OfflinePage(html: page, rules: rules, open: open, failed: { failed = true })
            } else {
                ProgressView("Preparing preview").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: theme.id) {
            do {
                if kind == .html { rules = try await Self.offline.value }
                let html = try await kind.page(text, theme: theme)
                try Task.checkCancellation()
                page = html
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }
}

/// A single, selectable document. No per-line text controls, keyboard focus,
/// remote base URL, shared browser data or JavaScript bridge.
private struct OfflinePage: UIViewRepresentable {
    let html: String
    let rules: WKContentRuleList?
    let open: (URL) -> Void
    let failed: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        if let rules { configuration.userContentController.add(rules) }
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        if rules == nil {
            view.isOpaque = false
            view.backgroundColor = .clear
        }
        view.allowsLinkPreview = false
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        let coordinator = context.coordinator
        coordinator.open = open
        coordinator.failed = failed
        // Live SSH output frequently invalidates the workspace. Leave scrolling
        // and selection alone unless the document itself actually changed.
        guard coordinator.html != html else { return }
        coordinator.html = html
        coordinator.loadingDocument = true
        view.loadHTMLString(html, baseURL: nil)
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var html: String?
        var loadingDocument = false
        var open: ((URL) -> Void)?
        var failed: (() -> Void)?

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            let url = action.request.url
            if loadingDocument, action.navigationType == .other, action.targetFrame?.isMainFrame == true,
               url?.absoluteString == "about:blank" {
                loadingDocument = false
                decisionHandler(.allow)
                return
            }
            if action.navigationType == .linkActivated, action.targetFrame?.isMainFrame == true,
               url?.absoluteString.hasPrefix("about:blank#") == true {
                decisionHandler(.allow)
                return
            }
            decisionHandler(.cancel)
            if action.navigationType == .linkActivated, action.sourceFrame.isMainFrame,
               let raw = url?.absoluteString, let link = BrowserLink.url(raw) { open?(link) }
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { failed?() }
    }
}

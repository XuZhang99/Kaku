import Foundation

@main enum DocumentPathTests {
    static func main() {
        func parse(_ link: String) -> DocumentPath? {
            DocumentPath(link: link, hosts: ["build-mac", "100.64.0.12"])
        }
        let doc = parse("file:///work/%E6%8A%A5%E5%91%8A%20v2.HTML#L32C9")
        precondition(doc?.value == "/work/报告 v2.HTML" && doc?.line == 32 && doc?.column == 9)
        let local = parse("file://localhost/home/notes.markdown:17:4")
        precondition(local?.value == "/home/notes.markdown" && local?.line == 17 && local?.column == 4)
        precondition(parse("file://BUILD-MAC/work/demo.htm")?.value == "/work/demo.htm")
        precondition(parse("file://100.64.0.12/work/notes.md")?.value == "/work/notes.md")
        precondition(parse("./apps/report.html")?.value == "./apps/report.html")
        precondition(parse("~/drafts/Preview.md#L1")?.line == 1)
        precondition(parse("03.html:45")?.line == 45)
        precondition(parse("Design v1.htm")?.value == "Design v1.htm")
        let links = "📝 [查看报告](<./Design v1.htm>) and [Notes](notes.md#L2)"
        let title = (links as NSString).range(of: "查看").location
        let notes = (links as NSString).range(of: "Notes").location
        precondition(DocumentPath.inlineTarget(in: links, at: title) == "./Design v1.htm")
        precondition(DocumentPath.inlineTarget(in: links, at: notes) == "notes.md#L2")
        precondition(DocumentPath.inlineTarget(in: links, at: 0) == nil)
        for raw in ["", "file:///secret", "file://other/report.html", "file://user@build-mac/demo.html",
                    "file://build-mac:22/demo.html", "//host/report.htm", "ssh://build-mac/demo.html",
                    "https://example.org/index.html", "file:///bad%00file.html", "foo%0Abar.md", "foo%5Cbar.md",
                    "file:///spoof%E2%80%AE.html", "data:text/html,demo.html", "javascript:demo.html",
                    "demo.html?next=report.md", "demo.html.exe", "report.md/", "cat\nreport.md",
                    "file:///a%2Fb.html/secret", String(repeating: "a", count: 4096) + ".md"] {
            precondition(parse(raw) == nil, raw)
        }
        print("PASS: document names, OSC 8 paths, positions, host matching and invalid links")
    }
}

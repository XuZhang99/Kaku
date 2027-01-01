import Foundation

@main enum MarkdownReaderTests {
    static func main() throws {
        let sample = #"""
        # 项目 **Roadmap**

        - [x] **Release**
          - [ ] _Review_

        > See `git status` and [notes](https://example.org/a?x=1&y=2).

        | Device | State | Notes |
        | :-- | :-: | --: |
        | | **OK** now | |

        3. Three
        4. Four

        ---

        ```html
        <script>alert('example')</script>
        | **source** |
        ```
        """#
        let html = try MarkdownReader.render(sample.replacingOccurrences(of: "\n", with: "\r\n"))
        for part in ["<h1>项目 <strong>Roadmap</strong></h1>", "disabled checked", "disabled>",
                     "<em>Review</em>", "<blockquote>", "<code>git status</code>",
                     #"href="https://example.org/a?x=1&amp;y=2""#,
                     #"<td></td><td style="text-align:center"><strong>OK</strong> now</td><td></td>"#,
                     #"<li value="3">"#, "<hr>", "<pre><code>&lt;script&gt;", "| **source** |"] {
            precondition(html.contains(part), part)
        }
        precondition(!html.contains("Device |") && !html.contains("```"))
        let input = #"""
        [Not a link](javascript:alert(1)) [key](file:///key)
        ![Alt text](https://example.org/pixel)

        <script>test</script>
        """#
        let safe = try MarkdownReader.render(input)
        precondition(!safe.contains("href=") && !safe.contains("<script") && !safe.contains("<img"))
        precondition(safe.contains("Alt text"))
        print("PASS: Markdown hierarchy, empty table cells, task lists, code and untrusted content")
    }
}

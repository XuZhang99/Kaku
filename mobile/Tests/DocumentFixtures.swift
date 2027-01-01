// Only included in the disposable simulator and UI test apps.
enum DocumentFixtures {
    static let markdown = #"""
    # Session handoff

    Review the **connection flow** before merging. Keep the `tmux` session alive during a network change.

    ## Verification

    | Device | Preview | Resume |
    | :--- | :--- | :--- |
    | iPhone | Ready | Passed |
    | iPad | Ready | Passed |

    - [x] Render headings and tables
    - [x] 文字可以跨行选取，也可以复制
    - [ ] Check the next release

    > The original file stays on the server.

    ### Reconnect

    ```sh
    tmux attach -t project
    printf '%s\n' 'Back online'
    ```

    [View details](https://example.org/details)

    """#
}

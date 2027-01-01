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

    static let html = #"""
    <!doctype html>
    <html lang="en">
    <head>
      <meta charset="utf-8">
      <meta name="viewport" content="width=device-width,initial-scale=1">
      <title>Build report</title>
      <style>
        * { box-sizing: border-box }
        body { background:#F5F7FC; color:#16253F; font:16px -apple-system,sans-serif; margin:0; padding:clamp(20px,5vw,42px) }
        header { font-size:12px; font-weight:600; letter-spacing:.14em; color:#4A5DC4; margin-top:4px }
        h1 { font-size:clamp(28px,6vw,36px); margin:12px 0 8px; letter-spacing:-.04em }
        p { color:#526482; margin:0 0 22px; line-height:1.5 }
        article { border:1px solid #DDE5F2; border-radius:18px; padding:22px; background:white }
        b { display:block; font-size:32px; letter-spacing:-.03em }
        small { display:block; color:#637699; margin:4px 0 }
        svg { width:100%; margin:16px 0 }
        footer { display:flex; justify-content:space-between; gap:6px; margin-top:22px }
        footer b { font-size:21px }
      </style>
    </head>
    <body>
      <header>RELEASE REPORT</header>
      <h1>Build performance</h1>
      <p>Mobile · Last 7 days</p>
      <article>
        <small>Successful builds</small><b>98.4%</b>
        <svg viewBox="0 0 300 105" aria-label="Successful builds by day">
          <path fill="#EDEFFF" d="M0 85L50 62L100 69L150 37L200 47L250 22L300 8V105H0Z"/>
          <path fill="none" stroke="#5969DA" stroke-width="4" d="M0 85L50 62L100 69L150 37L200 47L250 22L300 8"/>
        </svg>
        <footer>
          <div><small>Runs</small><b>192</b></div>
          <div><small>Passed</small><b>189</b></div>
          <div><small>Median</small><b>3m 12s</b></div>
        </footer>
      </article>
      <script>document.body.innerHTML = "Script executed"</script>
    </body>
    </html>
    """#
}

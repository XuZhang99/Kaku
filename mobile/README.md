# Kaku Mobile 0.8

Native SwiftUI and UIKit terminal for iPhone and iPad, targeting iOS and iPadOS 17 or later on arm64. The app embeds SwiftTerm and a Go SSH client with an in-process Tailscale node. It runs independently of the macOS Kaku GUI.

## Run

The **KakuMobile-Xcode.zip** distribution includes KakuNet.xcframework for devices and Apple Silicon simulators. In a **fresh source checkout** without this framework, run `Network/build.sh` from the mobile directory first. The build needs Xcode and Go 1.27.5. If the active developer directory is Command Line Tools, first set `export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` in that shell. Open `KakuMobile.xcodeproj`, select the KakuMobile scheme, choose an iPhone or iPad simulator, and press Run. For a physical device, choose your own signing team and a unique bundle identifier. No signing credentials are included.

The initial Local console implements a small set of commands in the app's Documents folder. Type `help` for the list. It cannot launch a shell, run arbitrary binaries or install packages. Use a remote SSH session to work with development tools.

## Themes

Kaku follows the system appearance by default, using **Tokyo Night** in dark mode and **Tokyo Night Day** in light mode. Upgrades keep saved theme choices and favorites. Both defaults appear first in **Settings → Themes**, also available from the palette in the terminal header.

Tap a theme to apply it immediately. The preview is an example, and no command is sent to your shell. Browse the 1,005 bundled themes offline, search by name, filter by brightness or tap a star to keep a favorite.

- Selecting a theme sets a fixed appearance and remembers it as the latest light or dark choice. For a custom day and night pair, choose one light theme, choose one dark theme, then enable **Follow system**. The two names under the switch show which pair is active. Disabling it keeps the current theme.
- **Settings → App Icon** offers Kaku, Frost, Tide, Sunset, Iris and Classic. Select an icon to apply it. The Default, Dark, Clear and Tinted controls preview system styles. Set the actual style and tint on your Home Screen.
- The same theme is applied to local and remote terminals, including inactive tabs and new sessions. The app updates the foreground, background, cursor, selection, 16 ANSI colors and interface controls without clearing terminal buffers or reconnecting. Applications that send their own RGB colors can still override the terminal defaults.
- Preferences and favorites are saved on this device. No theme data is fetched at runtime. The palette catalog comes from Kaku’s desktop schemes and retains available author and origin metadata. Mobile adapts interface contrast and selected ANSI entries for SwiftTerm. Desktop Lua overrides and indexed color remaps are outside this catalog.

In the repository, run `python3 Tools/generate_themes.py` from the mobile directory after updating `config/src/scheme_data.rs` and use `--check` to validate the snapshot. This step requires Python 3.11 or later and the desktop sources. The standalone Xcode archive already contains the generated resource.

## Terminal controls

Use **⌘** in the header or **⇧⌘P** for a searchable list of actions and sessions. **⌘,** opens Settings. Change the font, size, line spacing, cursor, scrollback, link handling, mouse reporting, copy on selection and retry budget. Pinch to change font size or use **⌘+**, **⌘−** and **⌘0**. Swipe with two fingers to change sessions. **⇧⌘[** and **⇧⌘]** cycle through the same list. **⌘1** opens Local, **⌘2–8** select SSH sessions, **⌘9** goes to the last session and **⌘W** asks before closing.

- Kaku handles its Command shortcuts locally even when an interactive terminal app requests key release events through the Kitty keyboard protocol. **Ctrl+C** and **Ctrl+D** go to the terminal. The default Agents bar and the Shell bar put **^D** next to **^C**. On an empty remote shell prompt, **^D** can log you out.
- **⌘F** finds text across the terminal buffer. Use the magnifying glass for case-sensitive and regex modes. Move between matches using the up and down arrows. **⌘K** clears scrollback.
- Swipe vertically with one finger to scroll. When Codex or another terminal app requests mouse input, Kaku sends wheel events at the starting point of the swipe. A fast flick coasts briefly. Touch the terminal to stop it, or enable Reduce Motion to disable that extra movement. Drag horizontally to begin a mouse drag.
- Hold a word for half a second to select it locally, even inside Codex. On supported devices, a light tap marks the first selected text. Turn it off in **Settings → Haptic feedback**. Keep holding and drag to extend the selection, or lift your finger and move either handle. Use **Copy**, **Share** or **Clear** in the shortcut bar. Swipe away from the handles to resume scrolling in Codex. Hold blank space for **Paste**.
- Tap a web address to inspect the destination. Web links and Markdown or HTML file previews work on your iPhone or iPad even when the remote app uses mouse reporting. Other clicks still reach the app. File references include line and column information when present. You can copy or share selected terminal output, or add it to a remote session's Agent draft.
- In **Settings → Shortcut bar**, choose Shell, Vim, tmux or Agents. Customize a preset to reorder keys or add control sequences.

## Code snippets

Tap **</>** on the terminal bar to open **Code snippets**. Search by name or code. Tap a row to insert its contents at the cursor in the session named above the list. Kaku leaves Return to you.

- Tap **+** to name a snippet and type or paste code. Choose **Save** to keep it for later or **Save and insert** to use it immediately. The editor preserves indentation and literal punctuation. Its keyboard bar includes Tab and quotes.
- Enable **Pin to shortcut bar** for one-tap insertion. Scroll horizontally past the keys to reach pinned snippets. Existing single-line shortcuts move here automatically.
- Long-press terminal text, adjust the handles and tap **</>** to save the selection as a snippet.
- Use **…** on a row to edit, pin, copy or delete it. You can also manage snippets in **Settings → Code snippets**.

Snippets can contain up to 32 KB of UTF-8 text. Kaku normalizes line endings to LF. Multiple lines and tabs require bracketed paste in the remote application. Otherwise Kaku offers **Copy code** so a newline cannot submit a command unexpectedly. The Local console accepts a single line up to 4 KB including existing input.

Snippets are stored in the app's Application Support folder and survive a terminal settings reset. Keep passwords, private keys and tokens out of snippets.

## Connect and authenticate

1. Tap **+** or press ⌘T for direct SSH. For the embedded network, tap **Tailscale** between **Find** and **Settings** in the iPad sidebar or tap the **nine dots** in the header on either device. Choose **Connect to Tailscale**, sign in through the system browser and select a device. The nine dots show a checkmark in the header, sidebar, Settings and Tailscale panel while connected. Available peers also appear under **Tailnet devices** in the sidebar. Kaku joins as `kaku-mobile`. Device approval and tailnet access rules still apply.
2. Supply a username and port. Choose **Password**, enter your password and press **Go** on the onscreen keyboard or **Return** on a hardware keyboard to connect. Leave the field empty for servers accepting passwordless SSH, including appropriately configured Tailscale SSH hosts. Keyboard-interactive, agent forwarding and interactive Tailscale SSH re-authentication are outside this build.
3. For key authentication select **Private key → Import from Files**. Select a private key, not its .pub companion. The client uses [Go SSH's key parsers](https://pkg.go.dev/golang.org/x/crypto/ssh#ParsePrivateKey), including OpenSSH Ed25519 keys with or without a passphrase and supported PEM keys. File size is limited to 128 KB. Supply the passphrase for an encrypted key. A bad key does not trigger password fallback.
4. **Save to Keychain** is optional and stores the original key under a name you choose, with [WhenUnlockedThisDeviceOnly](https://developer.apple.com/documentation/security/ksecattraccessiblewhenunlockedthisdeviceonly). To remove a saved key, choose it from Keychain, tap the trash icon and confirm. This leaves the original file and open sessions alone. Kaku does not save passwords or passphrases to disk. An authenticated tab keeps its password or unlocked signer in memory for reconnection until closed. Close the tab to release it.
5. Verify the displayed SHA-256 fingerprint against a trusted source before tapping **Trust & remember**. For a one-time login, turn off **Remember server** in the connection form and choose **Trust this session**.

**Settings → Connections → Auto-connect Tailscale** is on by default. Once you sign in, Kaku reconnects the saved device on each cold launch, including after an upgrade. Turning it off leaves the current connection alone. **Disconnect** keeps Kaku offline when you return from another app. With auto-connect on, quitting and relaunching reconnects the node. SSH sessions still require an explicit connection.

Only sessions opened from the Tailscale device list, their saved entries or their workspaces use tsnet. Each attempt rechecks peer membership by IP. There is no direct fallback or system VPN. Direct SSH uses the system network. **Disconnect** closes the Tailscale tabs, keeps direct tabs open and preserves the node identity in protected Application Support storage excluded from backup. Remove the device from the Tailscale admin console to revoke it.

## Saved servers

**Remember server** is on by default for new connections. Kaku saves an entry only after SSH authentication succeeds and the terminal opens. Failed sign-ins and rejected host fingerprints leave the list unchanged. Turning the switch off skips saving that login and leaves any previous entry intact.

- Tap **+** for the two most recently used servers and **View all** for longer lists. The session menu and iPad sidebar also offer **Saved servers**. Search by host, username, port or tmux name. Opening a Tailscale device shows saved logins for that peer.
- Choose an entry and tap **Connect** or **Resume**. Pressing **Return** in the password field performs the same action. A regular SSH connection opens a fresh shell. Saved tmux bookmarks from previous builds still reattach to the named session. Kaku never starts SSH solely because the app launched.
- The protected file contains the host, username, port, direct or Tailscale route, optional tmux session, verified host fingerprint and authentication choice. It can reference a named Keychain item. Passwords, private key bytes, passphrases and terminal output stay out of the list. Import a temporary key again after closing its session.
- Signing in again moves the matching entry to the top. Different accounts, ports, routes and tmux session names stay separate. Even when you type the host again, Kaku checks the saved fingerprint for that host, port and route before authentication.
- View fingerprints in **Settings → SSH & tmux**. Swipe left on a server and tap **Forget** to remove it. This keeps open tabs, named workspaces and Keychain items. If the host key changes, verify the change with the server owner before forgetting the old entries for that endpoint and connecting again.

## Sessions and recovery

Use **+** to open additional sessions. The title menu switches sessions, renames a tab locally or closes it. On iPad use the sidebar and long-press for actions. Each terminal has its own SSH transport, output, scrollback, agent choice and draft. Switching tabs leaves the other sessions running. Closing a tab discards its draft and stops any retry.

For long-running work, install [tmux](https://man.openbsd.org/tmux) on the remote host and make it available to noninteractive SSH commands. Enable **Use tmux** and enter a distinct session name for each workspace. Use 1–64 ASCII letters, digits, underscores or hyphens starting with a letter or digit.

- The initial connection runs `tmux new-session -A -s NAME` in a PTY. Reusing a name intentionally joins that existing workspace. Kaku never forcibly detaches other clients.
- On transport loss, a previously connected tmux tab retries after 1, 2, 4 and 8 seconds in the foreground. A keepalive checks idle transports every 25 seconds and on return to the foreground. iOS may suspend or terminate the app. The remote server must keep tmux running.
- Reconnection runs `tmux attach-session -t '=NAME'` with the exact name. It does not replay typed commands or create a replacement if the original session vanished. An explicit exit or a failed login does not trigger automatic retries. Use **Reconnect** when a network outage lasts longer. A regular shell reconnect opens a fresh shell.
- For recovery after an app restart, leave **Remember server** on. Tap **+**, choose the entry with the tmux session name and authenticate again. For tailnet targets, wait for the Tailscale checkmark or connect manually. To open a plain shell on the same server, turn off **Use tmux** in the sign-in form.

## Panes and workspaces

Choose **Split right** (⌘D) or **Split below** (⇧⌘D) in the session menu. Pick a hidden tab or create an SSH session. Nest splits up to six panes. Tap an inactive pane to focus it, drag a divider to resize, double-tap the divider to center it, and double-tap a pane title or use **⇧⌘Return** to zoom. A narrow window shows only the focused pane with a switcher. Expanding the window restores the layout. Hiding a pane leaves its session running.

Use **Project shortcuts** on a session to set a directory and an optional command. These are manual insertions. Open **Workspaces** in the session menu or iPad sidebar to save the layout, focus, labels, agent choice, shortcuts, verified destinations and references to named keys. You can include hidden tabs. Save under the same name and confirm to update. Swipe to remove a saved layout.

- Opening a workspace reuses matching sessions and keeps unrelated tabs open. Missing ones ask for sign-in. **Connect when opening** opts into using remembered passwordless logins, unencrypted Keychain identities or in-memory credentials of existing tabs. An encrypted key still needs its passphrase after relaunch.
- Wait for the Tailscale checkmark before opening a workspace containing peers. A saved tmux target reattaches by exact name. A plain shell is new after a disconnect. No startup command, directory change or draft is replayed. Keep secrets out of shortcut fields.

## Codex and Claude Code

Install and sign in to the CLI on the remote machine. In the SSH terminal, change to the desired project directory. Open **Agent** or press ⌘J. Choose a CLI and tap a shell command to insert it. Inspect the input and press **Return** yourself. Inside the running CLI use the slash-command section. CLI commands depend on the remote version.

- [Codex CLI](https://learn.chatgpt.com/docs/developer-commands?surface=cli) includes launch, `codex resume`, `codex resume --last`, diff and review shortcuts.
- [Claude Code](https://code.claude.com/docs/en/cli-reference) includes launch, `claude --resume`, `claude --continue`, context and usage [commands](https://code.claude.com/docs/en/commands).
- Drafts stay in memory per session when the panel closes. Inserting clears that draft and leaves Return to you. Text is limited to 32 KB. Multiline text requires the terminal's bracketed paste mode. Otherwise join the lines explicitly or continue editing. The touch strip provides Esc, Ctrl+C, arrows, Tab, Shift+Tab, Ctrl and Return. No agent hooks, background agent actions or approval settings are installed.

### Opening web links on this device

With **Settings → Open links & paths** on, tap an HTTP or HTTPS address in an existing session, including Codex, Claude Code and tmux. Check the actual URL, then choose **Open on this iPhone** or **Open on this iPad**. This also works for named OSC 8 links. A long press still selects text.

For a CLI that launches a browser itself, open **Agent** at a shell prompt. Enable **Forward browser requests** for this tab, choose a launch or resume command, review the inserted command and press **Return**. The switch affects new launches from the panel. Drafts, slash commands and already-running programs keep their original behavior.

- The launch command creates a private temporary directory on the SSH host and removes it on normal exit. It sets `BROWSER` and adds temporary `xdg-open` and `open` commands for the CLI and its children. It requires a POSIX shell, an executable temporary directory and a controlling terminal. Programs that bypass these commands can still open a remote browser.
- Kaku prompts for a matching request only in the active, connected tab while the terminal is in the foreground. The request itself never opens a web page. Turning off forwarding stops prompts. To restore the CLI's original environment, start it again with forwarding off.
- The helper sends OSC 7502 through the terminal. If tmux blocks passthrough, the helper prints a tappable URL in the pane instead. The helper leaves tmux settings alone.
- A localhost URL or login callback points to the device running the browser. For remote sign-in, use a device code if the CLI offers one, or set up a separate tunnel. Kaku does not forward ports.

## Agent activity

Open **Agent activity** (⇧⌘J) from the session menu, iPad sidebar or Agent tools. Filter for requests and errors, inspect the report and jump to its session. A terminal can report idle, working, waiting, completion and failure through OSC 7501. The mobile client answers its capability probe immediately, ignores child tasks for tab state and can also show OSC 9 progress. Program messages and titles are untrusted display text. A status event never approves a prompt or runs a command.

- Screen-based estimates for Codex and Claude Code are labeled. They can miss or misclassify prompts, especially with non-English output. Full reporting depends on the remote CLI and any tmux layer passing signals through. Kaku installs no hooks or settings.
- Turn on **Local notifications** explicitly in Settings for generic background alerts. Session names, titles, messages and terminal contents are excluded. No push service or continuous background SSH session is provided. iOS suspension can delay or prevent these alerts.

## Files and code

Open **Remote files** (⌘O) on a connected tab. The server must provide SFTP. The browser opens a separate channel on the same authenticated SSH connection, including over Tailscale. Enter a path, go up a folder, filter filenames, star favorites or show hidden entries. Use the menu to create a folder or text file. Each row offers rename, copy or insert path, and download to Files for regular files.

- **Upload** (⌘U) accepts Files, photos, screenshots and pasted images. Drop one file or image onto a remote pane to prepare an upload. Review the host, filename and directory before confirming. Photos may include location metadata. Files cannot exceed 256 MB. Progress and cancellation apply to the current transfer.
- Existing names are protected against accidental replacement. An optional paste uses the quoted path returned by the connected session. It checks the session and connection attempt again and does not add Return. Use **Folders & container paths** to map a host directory to an existing shared container mount. This also maps file references back to SSH paths. No Docker commands run.
- Tap a UTF-8 text file up to 512 KB to preview or edit it. Relative paths use the remote OSC 7 directory, the project folder or the SSH home. The browser skips control characters in filenames and does not preview symbolic links or special files.
- With **Settings → Open links & paths** enabled, tap a Markdown or HTML path in a connected terminal, including Codex or Claude Code, to read it directly over SFTP. Named OSC 8 file links work too. Choose **… → File reference** for the original path, containing folder and draft actions. Other terminal files keep their confirmation step outside mouse mode. Web addresses ending in .html still open the link confirmation.
- On iPad, Markdown and HTML previews fill the available app window from both terminal links and **Remote files**. Resize the window or rotate the iPad while reading. **Source** and **Edit** use the same space. Tap **Close** to return to the terminal or folder.
- Markdown opens as one selectable reading page with headings, lists, tables, quotes and code blocks. Swipe wide tables or code sideways. Choose **Source** to see the original text and jump to a line. **Edit → Preview** shows your draft without saving it. The reader displays image descriptions and treats embedded HTML as text. Tap a web link to inspect its address before opening it.
- **Static preview** shows .html and .htm files locally, including embedded CSS, SVG and data images. Only the selected document is read. Scripts, form submissions, redirects and external resources are blocked. A page that depends on JavaScript or separate assets can look incomplete. For best results ask Codex for a self-contained HTML file. Use **Source** to inspect the file or **Edit** to change it.
- A save compares the current content to the version opened, preserves ordinary permission bits and uses a sibling temporary file with the SFTP POSIX rename extension. Concurrent modifications after this check are still possible. Replacing an inode may change ownership or extended metadata. Use **Save a copy** when the original changed or atomic replacement is unavailable. After losing a connection, check the destination before retrying.

## Git diff

Open **Git diff** from a connected session, the iPad sidebar or the command palette. Enter the project directory on the SSH host, select **Unstaged**, **Staged** or **vs HEAD**, then tap **Load diff**. The app runs a fixed Git command on a separate SSH channel. It compares tracked files and skips external diffs, text conversion and submodules. You can view and share up to 512 KB of output.

## Verification

The network bridge uses Go 1.27.5, tailscale.com v1.106.8 and golang.org/x/crypto v0.59.0. The build disables tsnet log uploads. Test servers and simulator automation are excluded from the production target. Install tmux on the test Mac for full integration coverage.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
Tests/host.sh
Network/build.sh
xcodebuild -project KakuMobile.xcodeproj -scheme KakuMobile -configuration Debug -destination 'generic/platform=iOS Simulator' ARCHS=arm64 -derivedDataPath .build/Simulator build
xcodebuild -project KakuMobile.xcodeproj -scheme KakuMobile -configuration Release -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO -derivedDataPath .build/Device build
xcrun simctl list devices booted
# Set UDID to the identifier of one of the booted devices.
Tests/ui.sh "$UDID"
Tests/simulator.sh "$UDID"
```

The host script runs Swift checks for the local console, pane layouts, agent reports, document links, Markdown formatting, saved servers, snippet migration and paste safety, and wheel momentum at 30, 60 and 120 Hz. It also verifies Go modules, runs vet and enables the race detector for the network tests.

If a locked Mac rejects protected file writes, run `KAKU_STORAGE_SIMULATOR="$UDID" Tests/host.sh` with a booted iOS simulator on Apple silicon. This runs the saved server and snippet checks on iOS with file protection intact.

The UI script runs XCUITest on an isolated app identifier. It exercises search, external keyboard shortcuts, the SSH form, saved servers, split picker, Tailscale, alternate app icons, themes and Settings. It creates, saves, searches, edits, inserts and deletes snippets. A test-only terminal captures bytes from real gestures with Codex mouse modes enabled and checks flicks, native scrollback during output, dragging and text selection. Both simulator scripts remove their test apps afterwards. Run the scripts sequentially and use one device at a time for hardware keyboard tests.

The simulator harness builds a throwaway bundle, uses local Tailscale control, DERP and STUN servers, and generates a disposable encrypted SSH key. It verifies automatic Tailscale reconnection with the switch on, manual connection with it off, foregrounding after a disconnect, light and dark appearance changes, live updates across simultaneous tabs, persisted preferences after relaunch, Keychain operations, simultaneous tailnet and direct connections, shortcut bytes, Chinese multiline paste, session isolation, TCP loss, unchanged tmux pane PID on recovery and a new login through a persisted bookmark. The tmux fixture uses a dedicated socket and a fixed sleep process. Neither fixture executes commands received over SSH. The tests use an isolated tailnet.

The suite checks the outline symbols and captures Settings in light and dark mode. It captures Tailscale while disconnected, at a simulated sign-in prompt and on a connected test network. It checks failed sign-in and one-time login, encrypted key references, redaction, persistence across process restarts, fresh sign-in from saved servers and removal while connected. It also exercises keyboard command dispatch with and without terminal focus, wrapped paths after wide characters, settings and search, pane geometry, workspace recovery, the OSC 7501 query before DA1, SFTP transfers and conflicts, diff retrieval and shell exit markers. The network tests include a temporary local Git repository.

The simulator also compares the scrolling row layers with a full Core Graphics render. It checks box drawing, emoji, mixed scripts, color changes and row reuse after a terminal scroll.

Browser tests use a local pseudo-terminal with stub CLIs, a fixed SSH exchange and a test-only iOS URL handler. They check forwarded requests, tap delivery with mouse tracking enabled, cancellation, URL validation and cleanup without opening external websites.

The document tests tap plain and labeled paths with mouse tracking enabled. They check text selection during terminal output, source line jumps, unsaved edits, link confirmation and inline script blocking. The SFTP smoke test serves a page with external resources and a redirect pointing to a local listener. Any request to that listener fails the test.

## Attribution

Kaku at 02e4f4a5 supplied the desktop palette, the original prompt mark and JetBrains Mono font. The mobile icons use layered SVG artwork in Resources/AppIcon*.icon. After editing them with Icon Composer, run `Tools/render-icon-previews.sh` with Xcode 27 to refresh the Settings previews. The SwiftTerm integration follows the native approach in Kaku's historical 7fdb6d12 client with a separate transport. Packages/SwiftTerm contains v1.21.0 library sources with a static build identity and a library-only manifest. See Resources/Notices.txt, Resources/NetworkNotices.txt and Packages/SwiftTerm/LICENSE.

# Kaku Mobile 0.8

Native SwiftUI and UIKit terminal for iPhone and iPad, targeting iOS and iPadOS 17 or later on arm64. The app embeds SwiftTerm and a Go SSH client with an in-process Tailscale node. It runs independently of the macOS Kaku GUI.

## Run

The **KakuMobile-Xcode.zip** distribution includes KakuNet.xcframework for devices and Apple Silicon simulators. In a **fresh source checkout** without this framework, run `Network/build.sh` from the mobile directory first. The build needs Xcode and Go 1.27.5. If the active developer directory is Command Line Tools, first set `export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` in that shell. Open `KakuMobile.xcodeproj`, select the KakuMobile scheme, choose an iPhone or iPad simulator, and press Run. For a physical device, choose your own signing team and a unique bundle identifier. No signing credentials are included.

The initial Local console implements a small set of commands in the app's Documents folder. Type `help` for the list. It cannot launch a shell, run arbitrary binaries or install packages. Use a remote SSH session to work with development tools.

## Themes

Tap the **palette** in the terminal header or use **Settings → Themes**. Tap a theme to apply it immediately. The preview is an example, and no command is sent to your shell. The default is Kaku Dark. Browse the 1,005 bundled themes offline, search by name, filter by brightness or tap a star to keep a favorite.

- Selecting a theme sets a fixed appearance and remembers it as the latest light or dark choice. For a custom day and night pair, choose one light theme, choose one dark theme, then enable **Follow system**. The two names under the switch show which pair is active. Disabling it keeps the current theme.
- The same theme is applied to local and remote terminals, including inactive tabs and new sessions. The app updates the foreground, background, cursor, selection, 16 ANSI colors and interface controls without clearing terminal buffers or reconnecting. Applications that send their own RGB colors can still override the terminal defaults.
- Preferences and favorites are saved on this device. No theme data is fetched at runtime. The palette catalog comes from Kaku’s desktop schemes and retains available author and origin metadata. Mobile adapts interface contrast and selected ANSI entries for SwiftTerm. Desktop Lua overrides and indexed color remaps are outside this catalog.

In the repository, run `python3 Tools/generate_themes.py` from the mobile directory after updating `config/src/scheme_data.rs` and use `--check` to validate the snapshot. This step requires Python 3.11 or later and the desktop sources. The standalone Xcode archive already contains the generated resource.

## Terminal controls

Use **⌘** in the header or **⇧⌘P** for a searchable list of actions and sessions. **⌘,** opens Settings. Change the font, size, line spacing, cursor, scrollback, link handling, mouse reporting, copy on selection and retry budget. Pinch to change font size or use **⌘+**, **⌘−** and **⌘0**. Swipe with two fingers to change sessions. **⇧⌘[** and **⇧⌘]** cycle through the same list. **⌘1** opens Local, **⌘2–8** select SSH sessions, **⌘9** goes to the last session and **⌘W** asks before closing.

- Kaku handles its Command shortcuts locally even when an interactive terminal app requests key release events through the Kitty keyboard protocol. Control combinations such as **Ctrl+C** still go to the terminal.
- **⌘F** finds text across the terminal buffer. Use the magnifying glass for case-sensitive and regex modes. Move between matches using the up and down arrows. **⌘K** clears scrollback.
- Tap a web address to inspect it before opening. File references include line and column information when present. Apps using mouse reporting can capture taps. Long-press to select, copy or share terminal output, or add it to a remote session's Agent draft.
- In **Settings → Shortcut bar**, choose Shell, Vim, tmux or Agents. Customize a preset to reorder keys, add control sequences or create single-line text shortcuts. Snippets are stored locally in preferences. Avoid secrets.

## Connect and authenticate

1. Tap **+** or press ⌘T for direct SSH. For the embedded network, tap **Tailscale** between **Find** and **Settings** in the iPad sidebar or tap the **nine dots** in the header on either device. Choose **Connect to Tailscale**, sign in through the system browser and select a device. Both icons show a checkmark while connected. Available peers also appear under **Tailnet devices** in the sidebar. Kaku joins as `kaku-mobile`. Device approval and tailnet access rules still apply.
2. Supply a username and port. Choose **Password** for password login, or leave the field empty for servers accepting passwordless SSH, including appropriately configured Tailscale SSH hosts. Keyboard-interactive, agent forwarding and interactive Tailscale SSH re-authentication are outside this build.
3. For key authentication select **Private key → Import from Files**. Select a private key, not its .pub companion. The client uses [Go SSH's key parsers](https://pkg.go.dev/golang.org/x/crypto/ssh#ParsePrivateKey), including OpenSSH Ed25519 keys with or without a passphrase and supported PEM keys. File size is limited to 128 KB. Supply the passphrase for an encrypted key. A bad key does not trigger password fallback.
4. **Save to Keychain** is optional and stores the original key under a name you choose, with [WhenUnlockedThisDeviceOnly](https://developer.apple.com/documentation/security/ksecattraccessiblewhenunlockedthisdeviceonly). To remove a saved key, choose it from Keychain, tap the trash icon and confirm. This leaves the original file and open sessions alone. Kaku does not save passwords or passphrases to disk. An authenticated tab keeps its password or unlocked signer in memory for reconnection until closed. Close the tab to release it.
5. Verify the displayed SHA-256 fingerprint against a trusted source before tapping **Trust this session**. Retries check the same fingerprint before authenticating. If it changes, independently verify the change with the server owner. After a legitimate rotation, forget the old bookmark and make a new connection.

Only sessions opened from the Tailscale device list or their bookmarks use tsnet. Each attempt rechecks peer membership by IP. There is no direct fallback or system VPN. Direct SSH uses the system network. **Disconnect** closes the Tailscale tabs, keeps direct tabs open and preserves the node identity in protected Application Support storage excluded from backup. Remove the device from the Tailscale admin console to revoke it.

## Sessions and recovery

Use **+** to open additional sessions. The title menu switches sessions, renames a tab locally or closes it. On iPad use the sidebar and long-press for actions. Each terminal has its own SSH transport, output, scrollback, agent choice and draft. Switching tabs leaves the other sessions running. Closing a tab discards its draft and stops any retry.

For long-running work, install [tmux](https://man.openbsd.org/tmux) on the remote host and make it available to noninteractive SSH commands. Enable **Use tmux** and enter a distinct session name for each workspace. Use 1–64 ASCII letters, digits, underscores or hyphens starting with a letter or digit.

- The initial connection runs `tmux new-session -A -s NAME` in a PTY. Reusing a name intentionally joins that existing workspace. Kaku never forcibly detaches other clients.
- On transport loss, a previously connected tmux tab retries after 1, 2, 4 and 8 seconds in the foreground. A keepalive checks idle transports every 25 seconds and on return to the foreground. iOS may suspend or terminate the app. The remote server must keep tmux running.
- Reconnection runs `tmux attach-session -t '=NAME'` with the exact name. It does not replay typed commands or create a replacement if the original session vanished. An explicit exit or a failed login does not trigger automatic retries. Use **Reconnect** when a network outage lasts longer. A regular shell reconnect opens a fresh shell.
- For recovery after an app restart, turn on **Remember destination** before connecting. Tap **+ → Resume tmux**, select the saved target and authenticate again. For tailnet targets, start Tailscale first. Swipe a bookmark to forget it. The protected bookmark file contains the target, username, SSH port, route, tmux name and verified host fingerprint. It contains no passwords, keys, passphrases or transcripts.

## Panes and workspaces

Choose **Split right** (⌘D) or **Split below** (⇧⌘D) in the session menu. Pick a hidden tab or create an SSH session. Nest splits up to six panes. Tap an inactive pane to focus it, drag a divider to resize, double-tap the divider to center it, and double-tap a pane title or use **⇧⌘Return** to zoom. A narrow window shows only the focused pane with a switcher. Expanding the window restores the layout. Hiding a pane leaves its session running.

Use **Project shortcuts** on a session to set a directory and an optional command. These are manual insertions. Open **Workspaces** in the session menu or iPad sidebar to save the layout, focus, labels, agent choice, shortcuts, verified destinations and references to named keys. You can include hidden tabs. Save under the same name and confirm to update. Swipe to remove a saved layout.

- Opening a workspace reuses matching sessions and keeps unrelated tabs open. Missing ones ask for sign-in. **Connect when opening** opts into using remembered passwordless logins, unencrypted Keychain identities or in-memory credentials of existing tabs. An encrypted key still needs its passphrase after relaunch.
- Start Tailscale before opening a workspace containing peers. A saved tmux target reattaches by exact name. A plain shell is new after a disconnect. No startup command, directory change or draft is replayed. Keep secrets out of shortcut fields.

## Codex and Claude Code

Install and sign in to the CLI on the remote machine. In the SSH terminal, change to the desired project directory. Open **Agent** or press ⌘J. Choose a CLI and tap a shell command to insert it. Inspect the input and press **Return** yourself. Inside the running CLI use the slash-command section. CLI commands depend on the remote version.

- [Codex CLI](https://learn.chatgpt.com/docs/developer-commands?surface=cli) includes launch, `codex resume`, `codex resume --last`, diff and review shortcuts.
- [Claude Code](https://code.claude.com/docs/en/cli-reference) includes launch, `claude --resume`, `claude --continue`, context and usage [commands](https://code.claude.com/docs/en/commands).
- Drafts stay in memory per session when the panel closes. Inserting clears that draft and leaves Return to you. Text is limited to 32 KB. Multiline text requires the terminal's bracketed paste mode. Otherwise join the lines explicitly or continue editing. The touch strip provides Esc, Ctrl+C, arrows, Tab, Shift+Tab, Ctrl and Return. No agent hooks, background agent actions or approval settings are installed.

## Agent activity

Open **Agent activity** (⇧⌘J) from the session menu, iPad sidebar or Agent tools. Filter for requests and errors, inspect the report and jump to its session. A terminal can report idle, working, waiting, completion and failure through OSC 7501. The mobile client answers its capability probe immediately, ignores child tasks for tab state and can also show OSC 9 progress. Program messages and titles are untrusted display text. A status event never approves a prompt or runs a command.

- Screen-based estimates for Codex and Claude Code are labeled. They can miss or misclassify prompts, especially with non-English output. Full reporting depends on the remote CLI and any tmux layer passing signals through. Kaku installs no hooks or settings.
- Turn on **Local notifications** explicitly in Settings for generic background alerts. Session names, titles, messages and terminal contents are excluded. No push service or continuous background SSH session is provided. iOS suspension can delay or prevent these alerts.

## Files and code

Open **Remote files** (⌘O) on a connected tab. The server must provide SFTP. The browser opens a separate channel on the same authenticated SSH connection, including over Tailscale. Enter a path, go up a folder, filter filenames, star favorites or show hidden entries. Use the menu to create a folder or text file. Each row offers rename, copy or insert path, and download to Files for regular files.

- **Upload** (⌘U) accepts Files, photos, screenshots and pasted images. Drop one file or image onto a remote pane to prepare an upload. Review the host, filename and directory before confirming. Photos may include location metadata. Files cannot exceed 256 MB. Progress and cancellation apply to the current transfer.
- Existing names are protected against accidental replacement. An optional paste uses the quoted path returned by the connected session. It checks the session and connection attempt again and does not add Return. Use **Folders & container paths** to map a host directory to an existing shared container mount. This also maps file references back to SSH paths. No Docker commands run.
- Tap a UTF-8 text file up to 512 KB to preview or edit it. Use line numbers to jump. A tapped terminal path opens a confirmation view first. Relative paths use the remote OSC 7 directory, the project folder or the SSH home. The browser skips control characters in filenames and does not preview symbolic links or special files.
- A save compares the current content to the version opened, preserves ordinary permission bits and uses a sibling temporary file with the SFTP POSIX rename extension. Concurrent modifications after this check are still possible. Replacing an inode may change ownership or extended metadata. Use **Save a copy** when the original changed or atomic replacement is unavailable. After losing a connection, check the destination before retrying.

## Kaku Assistant and Git review

Tap the **sparkles** next to the keyboard or press **⌘L**. In **Settings → Model & API key**, the default [DeepSeek API](https://api-docs.deepseek.com/) uses **deepseek-flash** and Chat Completions. Pick Pro or set a separate chat model to use for Ask, Explain and Review. Command and Fix use the default model. No API key ships with the app. Enter your own key. The default is in memory until app exit. **Remember in Keychain** is optional and scoped to the exact endpoint. Remove the saved key from the same settings page.

- Choose **Command** or start a request in the Assistant composer with **#** to generate a command. Kaku leaves ordinary terminal input alone. Select output and choose **Explain**, or attach the recent screen or last failed command. Failure boundaries and exit codes require the remote shell to emit OSC 133 C and D markers. Without markers, use a selection or the recent screen.
- **Git diff** runs a fixed Git command in a separate SSH channel when you tap **Load diff**. Select unstaged, staged or changes relative to HEAD. Enter the repository directory on the SSH host. The diff covers tracked files and skips external diffs, text conversion and submodules. Preview is capped at 512 KB. **Review** attaches at most the first 64 KB to an editable draft.
- **Review** in Assistant shows the destination, model, instructions, question and attachment before you send. Recent chat is opt-in and is never included across endpoints. Automatic masking only catches some credential formats. Review the entire request yourself. Sending can incur provider charges and is subject to that provider’s retention policy.
- Replies render Markdown and code with theme colors. Review and edit a single-line shell command before inserting it. You still press Return. Interrupted replies cannot be inserted. Stop cancels a request. Chat stays in memory per tab and clears when that tab closes. No terminal command is automatically executed.
- For custom services, enter an HTTPS API base such as a service root ending in /v1. The selected [Chat Completions](https://developers.openai.com/api/reference/resources/chat/subresources/completions/methods/create/) or [Responses](https://developers.openai.com/api/reference/resources/responses/methods/create/) path is appended once. Both JSON and [streamed replies](https://developers.openai.com/api/docs/guides/streaming-responses) are supported. Redirects are refused. HTTP is restricted to loopback. Model requests use the iOS network, separate from the embedded SSH tailnet.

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

The host script runs the Swift checks for the local console, pane layouts, agent reports and Assistant. It also verifies Go modules, runs vet and enables the race detector for the network tests. The UI script runs XCUITest on an isolated app identifier. It exercises real controls, including search, external keyboard shortcuts, the SSH form, split picker, Assistant drafts and themes. Both simulator scripts remove their test apps afterwards. Run the scripts sequentially and use one device at a time for hardware keyboard tests.

The simulator harness builds a throwaway bundle, uses local Tailscale control, DERP and STUN servers, and generates a disposable encrypted SSH key. It verifies light and dark appearance changes, live updates across simultaneous tabs, persisted preferences after relaunch, Keychain operations, simultaneous tailnet and direct connections, shortcut bytes, Chinese multiline paste, session isolation, TCP loss, unchanged tmux pane PID on recovery and a new login through a persisted bookmark. The tmux fixture uses a dedicated socket and a fixed sleep process. Neither fixture executes commands received over SSH. These tests do not contact live AI services or an owner's production tailnet.

The suite also exercises keyboard command dispatch with and without terminal focus, wrapped paths after wide characters, settings and search, pane geometry, workspace recovery, the OSC 7501 query before DA1, SFTP transfers and conflicts, diff retrieval, shell exit markers, key scoping and both Assistant protocols. The network tests include a temporary local Git repository. The standard suite never sends a prompt to a live model.

For an optional **billable** test against DeepSeek, run `Tests/live-deepseek.sh <booted-simulator-UDID>` from an interactive terminal. It prompts for a key without echo, passes it through a one-time FIFO to an isolated simulator bundle and sends one synthetic request for a working-directory command. The command is never executed. The test removes the bundle on exit.

## Attribution

Kaku at 02e4f4a5 supplied the desktop palette, icon and JetBrains Mono font. The SwiftTerm integration follows the native approach in Kaku's historical 7fdb6d12 client with a separate transport. Packages/SwiftTerm contains v1.21.0 library sources with a static build identity and a library-only manifest. See Resources/Notices.txt, Resources/NetworkNotices.txt and Packages/SwiftTerm/LICENSE.

# Kaku Mobile

A native terminal for iPhone and iPad running iOS or iPadOS 17 or later. Kaku uses SwiftUI, UIKit and SwiftTerm with an embedded SSH client and Tailscale node.

- Connect over SSH with a password or private key. Save verified servers and resume tmux sessions.
- Use multiple sessions, split panes, keyboard shortcuts and custom snippets.
- Work with Codex and Claude Code on a remote host. Open links locally and preview Markdown and HTML over SFTP.
- Choose from 1,005 themes and six app icons. Tokyo Night and Tokyo Night Day follow the system appearance by default.

## Run in Xcode

Install Xcode and Go 1.27.5 on a Mac. From the repository root, build the networking framework once and open the project.

```sh
cd mobile
./Network/build.sh
open KakuMobile.xcodeproj
```

Select the **KakuMobile** scheme, choose an iPhone or iPad simulator on Apple silicon and press Run. Rebuild the framework after changing the Go sources or dependencies.

## Project

- [Setup, usage and testing](mobile/README.md)
- [App sources](mobile/Sources) and [terminal library](mobile/Packages/SwiftTerm)
- [SSH, SFTP and Tailscale](mobile/Network)
- [Tests](mobile/Tests) and [resource tools](mobile/Tools)
- [License](LICENSE.md) and [third-party notices](NOTICE.md)

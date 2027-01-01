# Kaku Mobile agent guide

The iPhone and iPad app targets iOS and iPadOS 17 or later. Use the [mobile guide](mobile/README.md) for setup, behavior and test coverage.

## Repository map

- `mobile/KakuMobile.xcodeproj`, `mobile/App.xcconfig` and `mobile/Info.plist` define the Xcode project and its build settings.
- `mobile/Sources` contains the SwiftUI and UIKit app, session management, terminals and previews.
- `mobile/Packages/SwiftTerm` contains the local iOS terminal library and its license.
- `mobile/Network` contains the Go SSH, SFTP and Tailscale bridge. Rebuild it with `Network/build.sh` after changes.
- `mobile/Tools` generates the theme catalog and icon previews in `mobile/Resources`.
- `mobile/Tests` contains host tests, simulator integration checks and UI tests.

## Working rules

- Do not modify files outside this repository without showing the intended change and getting explicit confirmation.
- Use Git worktrees when creating branches and use `gh` for GitHub operations.
- Keep changes scoped. Inspect shared APIs before changing behavior. Keep user-visible changes separate from cleanup.
- Keep UI literals in English and keep Kaku free. Do not inject agent hooks, instructions or settings automatically.
- Preserve SSH host verification, Keychain protections and user-owned configuration. Do not commit credentials, signing files or generated frameworks.
- Preserve third-party licenses and source attributions.

## Verification

Run commands from `mobile/`. Build `KakuNet.xcframework` locally with `Network/build.sh` on a fresh checkout. Use `Tests/host.sh` for Swift and Go tests. Check generated palettes with `python3 Tools/generate_themes.py --check`.

For UI changes, build the KakuMobile scheme with Xcode and verify the affected flows in iPhone and iPad simulators. Run `Tests/ui.sh "$UDID"` and `Tests/simulator.sh "$UDID"` sequentially on a booted simulator. The integration suite needs tmux. The test harness uses isolated application identifiers.

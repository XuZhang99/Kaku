#!/bin/bash
# Offline after Go dependencies are available. No simulator required by default.
set -euo pipefail
cd "$(dirname "$0")/.."
out="$(mktemp -d "$PWD/.smoke.XXXXXX")"
trap 'rm -rf "$out"' EXIT
for spec in LocalShell PaneTree ProgramStatus BrowserLink MarkdownReader DocumentPath SavedServers CodeSnippet TerminalWheelMotion; do
    case "$spec" in
        PaneTree) sources=(Sources/PaneTree.swift Tests/PaneTests.swift) ;;
        MarkdownReader) sources=(Sources/BrowserLink.swift Sources/MarkdownReader.swift Tests/MarkdownReaderTests.swift) ;;
        DocumentPath) sources=(Sources/ProgramStatus.swift Sources/DocumentPath.swift Tests/DocumentPathTests.swift) ;;
        TerminalWheelMotion) sources=(Packages/SwiftTerm/Sources/SwiftTerm/iOS/TerminalWheelMotion.swift Tests/TerminalWheelMotionTests.swift) ;;
        *) sources=("Sources/$spec.swift" "Tests/${spec}Tests.swift") ;;
    esac
    if [[ -n "${KAKU_STORAGE_SIMULATOR:-}" && ( "$spec" == SavedServers || "$spec" == CodeSnippet ) ]]; then
        # A locked Mac can reject completeFileProtection. Keep the production
        # write options intact and exercise them on an unlocked simulator.
        xcrun --sdk iphonesimulator swiftc -target arm64-apple-ios17.0-simulator \
            -module-cache-path "$out/SimulatorModules" "${sources[@]}" -o "$out/$spec"
        xcrun simctl spawn "$KAKU_STORAGE_SIMULATOR" "$out/$spec"
    else
        xcrun swiftc -module-cache-path "$out/Modules" "${sources[@]}" -o "$out/$spec"
        "$out/$spec"
    fi
done
(
    cd Network
    go mod verify
    go vet -tags ts_omit_logtail ./...
    go test -mod=readonly -race -tags ts_omit_logtail -count=1 -timeout 140s -v .
)

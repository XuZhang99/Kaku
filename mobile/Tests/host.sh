#!/bin/bash
# Offline after Go dependencies are available. No simulator or API key required.
set -euo pipefail
cd "$(dirname "$0")/.."
out="$(mktemp -d "$PWD/.smoke.XXXXXX")"
trap 'rm -rf "$out"' EXIT
for spec in LocalShell PaneTree ProgramStatus Assistant; do
    case "$spec" in
        PaneTree) sources=(Sources/PaneTree.swift Tests/PaneTests.swift) ;;
        Assistant) sources=(Sources/AssistantAPI.swift Sources/AssistantChat.swift Tests/OfflineModel.swift Tests/AssistantTests.swift) ;;
        *) sources=("Sources/$spec.swift" "Tests/${spec}Tests.swift") ;;
    esac
    xcrun swiftc -module-cache-path "$out/Modules" "${sources[@]}" -o "$out/$spec"
    "$out/$spec"
done
(
    cd Network
    go mod verify
    go vet -tags ts_omit_logtail ./...
    go test -mod=readonly -race -tags ts_omit_logtail -count=1 -timeout 140s -v .
)

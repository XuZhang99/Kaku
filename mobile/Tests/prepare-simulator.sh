#!/bin/bash
# The smoke runner lives in a separate throwaway copy with its own app container.
set -euo pipefail
cd "$(dirname "$0")/.."
testdir="$1"
mkdir -p "$testdir/Tests"
cp -R Tests/UI "$testdir/Tests/"
cp -R App.xcconfig KakuMobile.xcodeproj Info.plist Sources Resources Packages KakuNet.xcframework "$testdir/"
cp Tests/SimulatorSmoke.swift Tests/DocumentFixtures.swift "$testdir/Sources/"
cp Tests/RenderProbe.swift "$testdir/Packages/SwiftTerm/Sources/SwiftTerm/"
sed -i '' '/\.environmentObject(app)/a\
                .task { await app.smoke() }
' "$testdir/Sources/App.swift"
sed -i '' 's/dev.kaku.mobile.prototype/dev.kaku.mobile.smoke/' "$testdir/App.xcconfig"

#!/bin/bash
# UI tests use an isolated app identifier and a simulator-specific build.
set -euo pipefail
cd "$(dirname "$0")/.."
device="$1"
shift
root="$(mktemp -d "$PWD/.smoke.XXXXXX")"
bundle="dev.kaku.mobile.ui.$(uuidgen)"
cleanup() {
    xcrun simctl uninstall "$device" "$bundle" >/dev/null 2>&1 || true
    xcrun simctl uninstall "$device" "$bundle.tests.xctrunner" >/dev/null 2>&1 || true
    rm -rf "$root"
}
trap cleanup EXIT
mkdir -p "$root/App/Tests"
cp -R App.xcconfig KakuMobile.xcodeproj Info.plist Sources Resources Packages KakuNet.xcframework "$root/App/"
cp -R Tests/UI "$root/App/Tests/"
cp Tests/TouchProbe.swift Tests/DocumentFixtures.swift "$root/App/Sources/"
cp Tests/TouchUITests.swift "$root/App/Tests/UI/"
sed -i '' -e 's/TerminalHome()/UITestHome()/' -e 's/= Workspace()/= uiTestWorkspace()/' "$root/App/Sources/App.swift"
sed -i '' "s/dev.kaku.mobile.prototype/$bundle/" "$root/App/App.xcconfig"
sed -i '' "s/dev.kaku.mobile.uitests/$bundle.tests/g" "$root/App/KakuMobile.xcodeproj/project.pbxproj"
xcodebuild test -project "$root/App/KakuMobile.xcodeproj" -scheme KakuMobile -configuration Debug \
    -destination "platform=iOS Simulator,id=$device" -derivedDataPath "$root/Build" \
    -parallel-testing-enabled NO ARCHS=arm64 "$@"

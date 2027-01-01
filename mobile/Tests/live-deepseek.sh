#!/bin/bash
# Explicit, billable integration check. The standard test suite never runs it.
set -euo pipefail
set +x
cd "$(dirname "$0")/.."
device="$1"
out="$(mktemp -d "$PWD/.smoke.XXXXXX")"
bundle="dev.kaku.mobile.live.$(uuidgen)"
cleanup() {
    unset api_token
    stty echo 2>/dev/null || true
    xcrun simctl uninstall "$device" "$bundle" >/dev/null 2>&1 || true
    rm -rf "$out"
}
trap cleanup EXIT
Tests/prepare-simulator.sh "$out/App"
cp Tests/LiveAssistant.swift "$out/App/Sources/SimulatorSmoke.swift"
sed -i '' "s/dev.kaku.mobile.smoke/$bundle/" "$out/App/App.xcconfig"
xcodebuild -project "$out/App/KakuMobile.xcodeproj" -scheme KakuMobile -configuration Debug \
    -destination 'generic/platform=iOS Simulator' -derivedDataPath "$out/Build" ARCHS=arm64 build >"$out/build.log" || {
        grep -F 'error:' "$out/build.log" | head -15
        exit 1
    }
xcrun simctl install "$device" "$out/Build/Build/Products/Debug-iphonesimulator/KakuMobile.app"
data="$(xcrun simctl get_app_container "$device" "$bundle" data)"
fifo="$data/tmp/deepseek-test-input"
mkfifo -m 600 "$fifo"
SIMCTL_CHILD_KAKU_LIVE_ASSISTANT=1 xcrun simctl launch "$device" "$bundle"
echo "Ready for one limited DeepSeek Flash request. Enter the API key without echo."
stty -echo
IFS= read -r api_token
stty echo
[[ -p "$fifo" ]]
printf "%s" "$api_token" > "$fifo"
unset api_token
for i in {1..125}; do
    if [[ -s "$data/Documents/live-result" ]]; then
        cat "$data/Documents/live-result"
        echo ""
        grep -q '^PASS' "$data/Documents/live-result"
        exit $?
    fi
    sleep 1
done
echo "No response received."
exit 1

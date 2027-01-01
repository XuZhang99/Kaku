#!/bin/bash
# Run against one booted iOS simulator. Tests use their own disposable bundle ID.
set -euo pipefail
cd "$(dirname "$0")/.."
command -v tmux >/dev/null || { echo "tmux is required on PATH"; exit 1; }
device="${1:?Pass a booted simulator UDID}"
out="$(mktemp -d "$PWD/.smoke.XXXXXX")"
bundle="dev.kaku.mobile.smoke.$(uuidgen)"
cleanup() {
    xcrun simctl uninstall "$device" "$bundle" >/dev/null 2>&1 || true
    rm -f "$out/fixture"
    if [[ -n "${server:-}" ]]; then wait "$server" || true; fi
    rm -rf "$out"
}
trap cleanup EXIT
Tests/prepare-simulator.sh "$out/App"
sed -i '' "s/dev.kaku.mobile.smoke/$bundle/" "$out/App/App.xcconfig"
xcodebuild -project "$out/App/KakuMobile.xcodeproj" -scheme KakuMobile -configuration Debug \
    -destination 'generic/platform=iOS Simulator' -derivedDataPath "$out/Build" ARCHS=arm64 build >"$out/build.log" 2>&1 || {
        grep -F 'error:' "$out/build.log" | tail -20 || tail -60 "$out/build.log"
        exit 1
    }
(cd Network && KAKU_SIM_FIXTURE="$out/fixture" go test -tags ts_omit_logtail -count=1 -run '^TestTailnet$' -timeout 12m .) &
server=$!
for i in {1..180}; do
    if [[ -s "$out/fixture" ]]; then break; fi
    kill -0 "$server" 2>/dev/null || exit 1
    sleep 1
done
export SIMCTL_CHILD_TS_CONTROL_URL="$(sed -n '1p' "$out/fixture")"
export SIMCTL_CHILD_FIXTURE_IP="$(sed -n '2p' "$out/fixture")"
export SIMCTL_CHILD_FIXTURE_KEY="$(sed -n '3p' "$out/fixture")"
export SIMCTL_CHILD_MUX_PORT="$(sed -n '4p' "$out/fixture")"
export SIMCTL_CHILD_MUX_KEY="$(sed -n '5p' "$out/fixture")"
[[ "$SIMCTL_CHILD_TS_CONTROL_URL" = http://127.0.0.1:* && -n "$SIMCTL_CHILD_FIXTURE_KEY" ]]
xcrun simctl install "$device" "$out/Build/Build/Products/Debug-iphonesimulator/KakuMobile.app"
data="$(xcrun simctl get_app_container "$device" "$bundle" data)"
cp "$out/fixture.key" "$data/Documents/disposable.key"
xcrun simctl launch "$device" "$bundle"
last=""
for i in {1..220}; do
    result="$(cat "$data/Documents/result.txt" 2>/dev/null || true)"
    if [[ "$result" != "$last" ]]; then
        echo "$result"
        last="$result"
        if [[ -n "${KAKU_SCREENSHOTS:-}" ]]; then
            case "$result" in
                Themes|ThemesLight|Light|Local|Settings|Palette|Tailscale|SSH|Files|Preview|Upload|Diff|Assistant|AssistantSetup|Draft|Sessions|LightSessions|Agent|Activity|Connected|Split|Stacked|Workspaces)
                    xcrun simctl io "$device" screenshot "$KAKU_SCREENSHOTS-$result.png" ;;
            esac
        fi
    fi
    case "$result" in
        PASS)
            xcrun simctl terminate "$device" "$bundle"
            SIMCTL_CHILD_CHECK_APPEARANCE=1 xcrun simctl launch "$device" "$bundle"
            for j in {1..15}; do
                if grep -q '^RESTORED$' "$data/Documents/result.txt"; then
                    echo 'PASS restored appearance'
                    exit 0
                fi
                sleep 1
            done
            echo "Appearance failed to restore"
            exit 1 ;;
        *failed*|*missing*) exit 1 ;;
    esac
    sleep 1
done
exit 1

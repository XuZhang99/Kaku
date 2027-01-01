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
export SIMCTL_CHILD_PASSWORD_PORT="$(sed -n '6p' "$out/fixture")"
export SIMCTL_CHILD_PASSWORD_PIN="$(sed -n '7p' "$out/fixture")"
export SIMCTL_CHILD_PREVIEW_SINK="$(sed -n '8p' "$out/fixture")"
[[ "$SIMCTL_CHILD_TS_CONTROL_URL" = http://127.0.0.1:* && -n "$SIMCTL_CHILD_FIXTURE_KEY" ]]
xcrun simctl install "$device" "$out/Build/Build/Products/Debug-iphonesimulator/KakuMobile.app"
data="$(xcrun simctl get_app_container "$device" "$bundle" data)"
cp "$out/fixture.key" "$data/Documents/disposable.key"
xcrun simctl launch "$device" "$bundle"
check_relaunch() {
    local expected="$1" result
    xcrun simctl terminate "$device" "$bundle"
    SIMCTL_CHILD_CHECK_APPEARANCE="$2" SIMCTL_CHILD_CHECK_AUTO_CONNECT="$3" xcrun simctl launch "$device" "$bundle"
    for j in {1..35}; do
        result="$(cat "$data/Documents/result.txt" 2>/dev/null || true)"
        if [[ "$result" == "$expected" ]]; then return 0; fi
        case "$result" in *failed*|*missing*) echo "$result"; return 1 ;; esac
        sleep 1
    done
    echo "Relaunch check failed for $expected ($result)"
    return 1
}
last=""
for i in {1..220}; do
    if [[ -f "$out/fixture.fetched" ]]; then
        echo "HTML isolation failed at $(cat "$out/fixture.fetched")"
        exit 1
    fi
    result="$(cat "$data/Documents/result.txt" 2>/dev/null || true)"
    if [[ "$result" != "$last" ]]; then
        echo "$result"
        last="$result"
        if [[ -n "${KAKU_SCREENSHOTS:-}" ]]; then
            case "$result" in
                Themes|ThemesLight|Light|Local|Settings|SettingsLight|Palette|Tailscale|TailscaleOff|TailscaleLogin|SSH|SavedServers|NewSession|Files|Preview|Markdown|HTML|Upload|Diff|Sessions|LightSessions|Agent|Activity|Connected|Split|Stacked|Workspaces|Link)
                    xcrun simctl io "$device" screenshot "$KAKU_SCREENSHOTS-$result.png" ;;
            esac
        fi
    fi
    case "$result" in
        PASS)
            check_relaunch RESTORED 1 ""
            echo 'PASS restored servers, verified new SSH logins, appearance and signed-in Tailscale node'
            check_relaunch DISABLED 0 off
            echo 'PASS disabled auto-connect, manual connection and disconnect'
            check_relaunch ENABLED 0 on
            echo 'PASS re-enabled auto-connect'
            exit 0 ;;
        *failed*|*missing*) exit 1 ;;
    esac
    sleep 1
done
exit 1

#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
out="$(mktemp -d "$PWD/.build.XXXXXX")"
trap 'rm -rf "$out"' EXIT
export GOOS=ios GOARCH=arm64 CGO_ENABLED=1
for sdk in iphonesimulator iphoneos; do
    platform=iphoneos
    if [[ $sdk == iphonesimulator ]]; then platform=ios-simulator; fi
    mkdir -p "$out/$sdk/headers"
    cat > "$out/$sdk/cc" <<CLANG
#!/bin/sh
exec "$(xcrun --sdk "$sdk" --find clang)" -arch arm64 -isysroot "$(xcrun --sdk "$sdk" --show-sdk-path)" -m${platform}-version-min=17.0 "\$@"
CLANG
    chmod +x "$out/$sdk/cc"
    export CC="$out/$sdk/cc"
    export CGO_CFLAGS="-O2 -m${platform}-version-min=17.0" CGO_LDFLAGS="-m${platform}-version-min=17.0"
    echo "Compiling tsnet and SSH for $sdk"
    go build -mod=readonly -buildmode=c-archive -tags ts_omit_logtail -trimpath -ldflags="-s -w" -o "$out/$sdk/libKakuNet.a" .
    cat > "$out/$sdk/headers/KakuNet.h" <<HEADER
#pragma once
// KakuCommand copies the request before returning. The caller frees KakuNext's result.
void KakuCommand(const char *json);
char *KakuNext(void);
HEADER
    echo 'module KakuNet { header "KakuNet.h" export * }' > "$out/$sdk/headers/module.modulemap"
done
xcodebuild -create-xcframework \
    -library "$out/iphoneos/libKakuNet.a" -headers "$out/iphoneos/headers" \
    -library "$out/iphonesimulator/libKakuNet.a" -headers "$out/iphonesimulator/headers" \
    -output "$out/KakuNet.xcframework"
if [[ -d ../KakuNet.xcframework ]]; then mv ../KakuNet.xcframework "$out/previous"; fi
mv "$out/KakuNet.xcframework" ..

#!/bin/bash
# Render the Settings previews from the same layered icons Xcode compiles.
set -euo pipefail
cd "$(dirname "$0")/.."
developer="${DEVELOPER_DIR:-$(xcode-select -p)}"
tool="$developer/../Applications/Icon Composer.app/Contents/Executables/ictool"
[[ -x "$tool" ]] || { echo 'Select Xcode with Icon Composer using DEVELOPER_DIR.' >&2; exit 1; }
out=Resources/Assets.xcassets
for source in Resources/AppIcon*.icon; do
    icon="$(basename "$source" .icon)"
    name="${icon#AppIcon-}"
    if [[ "$name" == AppIcon ]]; then name=Kaku; fi
    for mode in Default Dark Clear Tinted; do
        dir="$out/Preview$name$mode.imageset"
        mkdir -p "$dir"
        appearances=("$mode")
        tint=()
        if [[ "$mode" == Clear || "$mode" == Tinted ]]; then
            appearances=("${mode}Light" "${mode}Dark")
        fi
        if [[ "$mode" == Tinted ]]; then tint=(--tint-color 0.52 --tint-strength 0.75); fi
        for variant in "${appearances[@]}"; do
            "$tool" "$source" --export-image --output-file "$dir/$variant.png" --platform iOS \
                --rendition "$variant" --width 88 --height 88 --scale 3 --design-generation 27 \
                ${tint[@]+"${tint[@]}"} >/dev/null
        done
        cat > "$dir/Contents.json" <<EOF
{
  "images": [
    {"filename":"${appearances[0]}.png","idiom":"universal","scale":"3x"}$(if [[ ${#appearances[@]} -gt 1 ]]; then
        printf ',\n    {"filename":"%s.png","idiom":"universal","scale":"3x","appearances":[{"appearance":"luminosity","value":"dark"}]}' "${appearances[1]}"
    fi)
  ],
  "info": {"author":"xcode","version":1}
}
EOF
    done
done

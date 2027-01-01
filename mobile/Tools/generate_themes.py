#!/usr/bin/env python3
"""Export the bundled desktop color catalog for SwiftTerm. Requires Python 3.11+."""
import argparse
import json
from pathlib import Path
import re
import tomllib

MOBILE = Path(__file__).resolve().parent.parent
SOURCE = MOBILE.parent / "config/src/scheme_data.rs"
OUTPUT = MOBILE / "Resources/Themes.json"
FEATURED = (
    "Kaku Dark", "Kaku Light", "Pure Black", "Pure White", "Catppuccin Mocha",
    "Catppuccin Latte", "Dracula", "nord", "Tokyo Night", "Tokyo Night Day",
    "GruvboxDark", "GruvboxLight", "Solarized Dark (Gogh)", "Solarized Light (Gogh)",
)


def mix(a, b, amount):
    return sum(round((a >> i & 255) * (1 - amount) + (b >> i & 255) * amount) << i
               for i in (16, 8, 0))


def rgb(value, base=0):
    if re.fullmatch(r"#[a-fA-F0-9]{6}", value):
        return int(value[1:], 16)
    if value.startswith("rgba(") and value.endswith(")"):
        parts = value[5:-1].replace(",", " ").split()
        r, g, b, alpha = [float(p[:-1]) / 100 if p.endswith("%") else float(p) for p in parts]
        scale = 255 if "%" in parts[0] else 1
        return mix(base, (round(r * scale) << 16) + (round(g * scale) << 8) + round(b * scale), alpha)
    raise ValueError(value)


def luminance(c):
    channels = [(c >> i & 255) / 255 for i in (16, 8, 0)]
    linear = [v / 12.92 if v <= .04045 else ((v + .055) / 1.055) ** 2.4 for v in channels]
    return sum(v * w for v, w in zip(linear, (.2126, .7152, .0722)))


def contrast(a, b):
    low, high = sorted((luminance(a), luminance(b)))
    return (high + .05) / (low + .05)


def legible(color, background, minimum=4.5):
    target = 0xFFFFFF if luminance(background) < .179 else 0
    for n in range(21):
        candidate = mix(color, target, n / 20)
        if contrast(candidate, background) >= minimum:
            return candidate
    return target


def export(name, doc):
    c = doc["colors"]
    bg, fg = rgb(c["background"]), rgb(c["foreground"])
    dark = luminance(bg) < .179
    ansi = [rgb(value) for value in c["ansi"] + c["brights"]]
    if len(ansi) != 16:
        raise ValueError(name)
    # SwiftTerm uses the same index for foreground and background. Desktop
    # Kaku has additional background-only remapping that is unavailable here.
    if name in ("Kaku Dark", "Pure Black"):
        ansi[0], ansi[8], ansi[13] = bg, 0x9995AA, 0xBCA3FB
    # Separate interactive UI colors from the terminal palette. Many schemes
    # intentionally use low contrast or identical colors in some ANSI slots.
    surface = mix(bg, fg, .065)
    selected = mix(bg, fg, .15)
    accent = ansi[4]
    kaku = {
        "Kaku Dark": (0x1F1D28, 0x2F2B42, 0xBCA3FB),
        "Kaku Light": (0xF6F2E6, 0xE9E4D7, 0x744388),
        "Pure Black": (0x111017, 0x272531, 0xBCA3FB),
        "Pure White": (0xF2F2F2, 0xE5E5E5, 0x70438A),
    }
    if name in kaku:
        surface, selected, accent = kaku[name]
    cursor = legible(rgb(c.get("cursor_bg", c["foreground"]), bg), bg, 3)
    selection = rgb(c["selection_bg"], bg) if "selection_bg" in c else mix(bg, fg, .28)
    if contrast(selection, bg) < 1.15:
        selection = mix(bg, fg, .3)
    return dict(name=name, dark=dark, bg=bg, fg=fg, ansi=ansi,
                cursor=cursor, cursorText=legible(rgb(c.get("cursor_fg", c["background"]), bg), cursor),
                selection=selection, selectionText=legible(rgb(c.get("selection_fg", c["foreground"]), fg), selection),
                panel=surface, highlight=selected, tint=legible(accent, surface),
                success=legible(ansi[2], selected), warning=legible(ansi[3], surface),
                author=doc.get("metadata", {}).get("author"), origin=doc.get("metadata", {}).get("origin_url"))


def catalog():
    source = SOURCE.read_text(encoding="utf-8")
    entries = {}
    for line in source.splitlines():
        if not line.startswith('("'):
            continue
        # Each generated Rust tuple contains two escaped string literals.
        row = re.sub(r'\\u\{([a-fA-F0-9]+)\}', lambda m: chr(int(m[1], 16)), line[1:-2])
        name, scheme = json.loads("[" + row + "]")
        if name in entries:
            raise ValueError("Duplicate theme " + name)
        entries[name] = export(name, tomllib.loads(scheme))
    expected = int(re.search(r"pub const SCHEMES: .*; (\d+)\]", source)[1])
    if len(entries) != expected:
        raise ValueError(f"Found {len(entries)} of {expected} themes")
    ordered = [entries.pop(name) for name in FEATURED]
    return ordered + list(entries.values())


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    rows = catalog()
    result = "[\n" + ",\n".join(json.dumps(row, ensure_ascii=False, separators=(",", ":")) for row in rows) + "\n]\n"
    if args.check:
        if OUTPUT.read_text(encoding="utf-8") != result:
            raise SystemExit("Themes.json is stale. Run Tools/generate_themes.py.")
    else:
        OUTPUT.write_text(result, encoding="utf-8")
    print(f"{len(rows)} themes, {sum(row['dark'] for row in rows)} dark")

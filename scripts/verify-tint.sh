#!/bin/bash
# Proves the indicator follows System Settings > Liquid Glass: the same
# idle/light stage capture at NSGlassTintAmount 0 vs 100 must differ in
# disc luminance. Restores the user's value afterwards.
set -euo pipefail
cd "$(dirname "$0")/.."
if OLD="$(defaults read -g NSGlassTintAmount 2>/dev/null)"; then
    trap 'defaults write -g NSGlassTintAmount -int "$OLD"' EXIT
else
    trap 'defaults delete -g NSGlassTintAmount 2>/dev/null || true' EXIT
fi
# Dark stage: over a white backdrop regular glass is intrinsically faint
# at both settings; over dark, NSGlassTintAmount darkens the glass.
# Two shots per level, averaged: single-shot Δ was 10.8 vs threshold 8.
defaults write -g NSGlassTintAmount -int 0
scripts/capture-one.sh dark idle .agent/screenshots/tint-0.png
scripts/capture-one.sh dark idle .agent/screenshots/tint-0b.png
defaults write -g NSGlassTintAmount -int 100
scripts/capture-one.sh dark idle .agent/screenshots/tint-100.png
scripts/capture-one.sh dark idle .agent/screenshots/tint-100b.png
python3 - <<'PY'
from PIL import Image
def lum(path):
    im = Image.open(path).convert("RGB").crop((290, 198, 350, 258))
    return sum(sum(im.getpixel((x, y))) / 3 for x in range(0, 60, 2) for y in range(0, 60, 2)) / 900
# Pairs are deterministic settled captures, so averaging adds nothing:
# assert each pair reproduces within 2.0 and the level means differ > 8.
a0, a0b = lum(".agent/screenshots/tint-0.png"), lum(".agent/screenshots/tint-0b.png")
b0, b0b = lum(".agent/screenshots/tint-100.png"), lum(".agent/screenshots/tint-100b.png")
a, b = (a0 + a0b) / 2, (b0 + b0b) / 2
print(f"disc luminance NSGlassTintAmount 0: {a:.1f} (pair Δ{abs(a0-a0b):.1f})  100: {b:.1f} (pair Δ{abs(b0-b0b):.1f})  delta: {abs(a-b):.1f}")
assert abs(a0 - a0b) < 2.0 and abs(b0 - b0b) < 2.0, "tint captures not reproducible"
assert abs(a - b) > 8, "indicator did NOT follow NSGlassTintAmount"
print("TINT VERIFY OK")
PY

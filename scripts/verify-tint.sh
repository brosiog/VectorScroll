#!/bin/bash
# Proves the indicator follows System Settings > Liquid Glass: the same
# idle/light stage capture at NSGlassTintAmount 0 vs 100 must differ in
# disc luminance. Restores the user's value afterwards.
set -euo pipefail
cd "$(dirname "$0")/.."
OLD="$(defaults read -g NSGlassTintAmount 2>/dev/null || echo 0)"
trap 'defaults write -g NSGlassTintAmount -int "$OLD"' EXIT
# Dark stage: over a white backdrop regular glass is intrinsically faint
# at both settings; over dark, NSGlassTintAmount darkens the glass.
defaults write -g NSGlassTintAmount -int 0
scripts/capture-one.sh dark idle .agent/screenshots/tint-0.png
defaults write -g NSGlassTintAmount -int 100
scripts/capture-one.sh dark idle .agent/screenshots/tint-100.png
defaults write -g NSGlassTintAmount -int "$OLD"
python3 - <<'PY'
from PIL import Image
def lum(path):
    im = Image.open(path).convert("RGB").crop((290, 198, 350, 258))
    return sum(sum(im.getpixel((x, y))) / 3 for x in range(0, 60, 2) for y in range(0, 60, 2)) / 900
a, b = lum(".agent/screenshots/tint-0.png"), lum(".agent/screenshots/tint-100.png")
print(f"disc luminance NSGlassTintAmount 0: {a:.1f}  100: {b:.1f}  delta: {abs(a-b):.1f}")
assert abs(a - b) > 8, "indicator did NOT follow NSGlassTintAmount"
print("TINT VERIFY OK")
PY

#!/bin/bash
# Measure one vertical grid line in the shared interior of both lens shapes.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --product VectorScroll >/dev/null
mkdir -p .agent/screenshots
capture_grid() {
    local output=".agent/screenshots/grid-$1.png"
    rm -f "$output"
    VS_GRID=1 .build/release/VectorScroll --show-stage dark "$2" --self-capture "$output" 800
    test -s "$output"
}
VS_HIDE_INDICATOR=1 capture_grid bare idle
capture_grid idle idle
capture_grid diagonal diagonal
python3 - <<'PY'
from PIL import Image
from statistics import median

def line(name, rows):
    image = Image.open(f".agent/screenshots/grid-{name}.png").convert("L")
    assert image.size == (640, 428)
    peaks, contrasts = [], []
    for y in rows:
        values = [image.getpixel((x, y)) for x in range(319, 330)]
        contrasts.append(max(values) - min(values))
        peaks.append(319 + values.index(max(values)))
    return median(peaks), median(contrasts)

# Skip intersections with the horizontal grid. Compare the shoulder to
# the centre, where the same line should remain close to its bare x.
for name in ("bare", "idle", "diagonal"):
    shoulder, contrast = line(name, range(201, 205))
    centre, centre_contrast = line(name, range(216, 220))
    print(name, "shoulder / centre x", shoulder, centre, "contrast", contrast, centre_contrast)
    assert min(contrast, centre_contrast) > 15, "grid line indistinct"
    if name == "bare":
        assert shoulder == centre == 324
    elif name == "idle":
        idle_bend = shoulder - centre
    else:
        # A translated capsule can bend the line in the opposite direction.
        # Compare signed displacement to the idle field, not just magnitude.
        bend = shoulder - centre
        assert abs(bend) >= 1, "no measurable bend"
        assert abs(bend - idle_bend) >= 2, "stretch did not change refraction"
PY

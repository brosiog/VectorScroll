#!/bin/bash
# Durable evidence for the mask-clip mechanism: resizing NSGlassEffectView's
# own frame to the ellipse bbox does NOT deform the glass surface — it
# leaves a clipped shard (cornerRadius cap / surface anchored to original
# bounds). The pill therefore comes from a CAShapeLayer mask, not from
# deforming the glass (see GlassIndicatorView header).
# Usage: scripts/probe-glass-transform.sh
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --product VectorScroll >/dev/null
VS_PROBE_FRAME=1 scripts/capture-one.sh dark up ".agent/screenshots/probe-frame-up.png" 2.5
python3 - <<'PY'
from PIL import Image
def bbox(a, b):
    pa, pb = a.convert("RGB").crop((240, 148, 400, 308)), b.convert("RGB").crop((240, 148, 400, 308))
    xs, ys = [], []
    for y in range(160):
        for x in range(160):
            if sum(abs(c1 - c2) for c1, c2 in zip(pa.getpixel((x, y)), pb.getpixel((x, y)))) > 25:
                xs.append(x); ys.append(y)
    return (max(xs) - min(xs) + 1, max(ys) - min(ys) + 1) if xs else (0, 0)
idle = Image.open(".agent/screenshots/stage-dark-idle.png")
probe = Image.open(".agent/screenshots/probe-frame-up.png")
normal = Image.open(".agent/screenshots/stage-dark-up.png")
bp, bn = bbox(probe, idle), bbox(normal, idle)
print(f"frame-probe bbox vs idle: {bp}; mask-clip up bbox: {bn}")
# A working frame deformation would reproduce the clean 48x74 pill
# (height 74 from along=1.65). The shard stays ~disc height (48) —
# frame resize is not a deformation API.
assert bp[1] < 60, f"frame resize unexpectedly produced a pill ({bp}) — revisit mask approach"
print("PROBE OK: glass frame resize does not deform the glass surface (shard only)")
PY

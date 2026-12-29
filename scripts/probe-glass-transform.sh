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
# Affine probe: deform via glass-layer affine only (mask stays a disc).
# It warps the already-rendered surface, so the pill bbox matches the
# mask-clip capture — the refraction field itself is not deformed.
VS_AFFINE_DEFORM=1 scripts/capture-one.sh dark up ".agent/screenshots/probe-affine-up.png" 2.5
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
assert bp[1] < 55, f"frame resize unexpectedly produced a pill ({bp}) — revisit mask approach"
# Affine probe: bbox must equal the mask-clip capture (post-composite
# warp of the same surface, not a deformed refraction field), and the
# tight-crop step-2 mean diff must stay < 3 (the header's claim).
affine = Image.open(".agent/screenshots/probe-affine-up.png")
ba = bbox(affine, idle)
assert ba == bn, f"affine deform bbox {ba} != mask-clip {bn} — re-examine deformation model"
diffs = [sum(abs(x - y) for x, y in zip(affine.convert("RGB").getpixel((x, y)), normal.convert("RGB").getpixel((x, y))))
         for y in range(68, 388, 2) for x in range(160, 480, 2)]
mean_diff = sum(diffs) / len(diffs)
print(f"affine vs mask tight-crop step-2 mean diff: {mean_diff:.2f}")
assert mean_diff < 3, f"affine vs mask mean diff {mean_diff:.2f} >= 3"
print(f"PROBE OK: frame resize shards ({bp}); affine warp reproduces mask pill {ba} (refraction field fixed)")
PY

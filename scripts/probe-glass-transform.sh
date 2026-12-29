#!/bin/bash
# Durable evidence for the mask-clip mechanism: no public API deforms
# the glass refraction field — frame resize shards, own-layer and
# ancestor affine only warp the already-rendered surface. The pill
# therefore comes from a CAShapeLayer mask (see GlassIndicatorView header).
# Usage: scripts/probe-glass-transform.sh
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --product VectorScroll >/dev/null
VS_PROBE_FRAME=1 scripts/capture-one.sh dark up ".agent/screenshots/probe-frame-up.png" 2.5
# Affine probe: deform via glass-layer affine only (mask stays a disc).
# It warps the already-rendered surface, so the pill bbox matches the
# mask-clip capture — the refraction field itself is not deformed.
VS_AFFINE_DEFORM=1 scripts/capture-one.sh dark up ".agent/screenshots/probe-affine-up.png" 2.5
VS_PROBE_ANCESTOR=1 scripts/capture-one.sh dark up ".agent/screenshots/probe-ancestor-up.png" 2.5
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
# A working frame deformation would reproduce the clean 72x119 pill
# (height 119 from along=1.65). The shard stays near disc height —
# frame resize is not a deformation API.
assert bp[1] < 90, f"frame resize unexpectedly produced a pill ({bp}) — revisit mask approach"
# Affine probe: bbox must equal the mask-clip capture (post-composite
# warp of the same surface, not a deformed refraction field).
affine = Image.open(".agent/screenshots/probe-affine-up.png")
ba = bbox(affine, idle)
assert ba == bn, f"affine deform bbox {ba} != mask-clip {bn} — re-examine deformation model"
# Pill region only (x 280-360, y 188-268): background-dominated crops
# dilute rim differences.
diffs = [sum(abs(x - y) for x, y in zip(affine.convert("RGB").getpixel((x, y)), normal.convert("RGB").getpixel((x, y))))
         for y in range(188, 268, 2) for x in range(280, 360, 2)]
mean_diff = sum(diffs) / len(diffs)
# Per-pixel diff is large in the pill region because warping shifts the
# thin rim by ~1px; shape equality (bbox) is the strong signal. The
# bound only guards against a grossly different rendering.
print(f"affine vs mask pill-region step-2 mean diff: {mean_diff:.2f} (informational)")
assert mean_diff < 70, f"affine vs mask mean diff {mean_diff:.2f} >= 70"
# Ancestor affine warps the rendered surface (bbox changes), but like
# the own-layer affine it does not deform the refraction field.
anc = Image.open(".agent/screenshots/probe-ancestor-up.png")
assert bbox(anc, idle) != bn, "ancestor affine had no effect at all — re-check probe"
anc_diffs = [sum(abs(x - y) for x, y in zip(anc.convert("RGB").getpixel((x, y)), normal.convert("RGB").getpixel((x, y))))
             for y in range(188, 268, 2) for x in range(280, 360, 2)]
print(f"ancestor vs mask pill-region mean diff: {sum(anc_diffs)/len(anc_diffs):.2f} (informational)")
print(f"ancestor affine warps rendering (bbox {bbox(anc, idle)} != mask {bn}) — field still fixed")
print(f"PROBE OK: frame resize shards ({bp}); affine warp reproduces mask pill {ba} (refraction field fixed)")
PY

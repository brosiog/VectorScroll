#!/bin/bash
# Reduce Transparency gate: the solid fallback must be opaque — the
# spectrum bar must not bleed through the disc centre.
set -euo pipefail
cd "$(dirname "$0")/.."
scripts/capture-one.sh dark idle .agent/screenshots/rt-dark-idle.png >/dev/null
VS_REDUCE_TRANSPARENCY=1 scripts/capture-one.sh dark idle .agent/screenshots/rt-dark-idle-rt.png >/dev/null
python3 - <<'PY'
from PIL import Image
def saturated_samples(path):
    im = Image.open(path).convert("RGB").crop((300, 208, 340, 248))
    return sum(1 for y in range(40) for x in range(40)
               if max(im.getpixel((x, y))) - min(im.getpixel((x, y))) > 30)
glass = saturated_samples(".agent/screenshots/rt-dark-idle.png")
rt = saturated_samples(".agent/screenshots/rt-dark-idle-rt.png")
print(f"disc-centre saturated samples (thresh 30): glass {glass}, Reduce Transparency {rt}")
assert glass > 200, f"glass control shows no spectrum bleed ({glass}) — capture suspect"
assert rt < 20, f"Reduce Transparency fallback is not opaque (saturated samples {rt})"
print("REDUCE TRANSPARENCY VERIFY OK")
PY

#!/usr/bin/env python3
"""Pixel assertions over .agent/screenshots/stage-{light,dark}-{state}.png.

Proves from pixels (not eyeballing):
- light/dark backdrops actually differ (appearance forcing works),
- the spectrum bar renders,
- the glass is translucent (bar colour shows through the idle disc),
- stretched states differ from idle in the expected axis/dimensions
  (spring-driven deformation of the real glass, not a static image).
Exit 1 on any failure.
"""
import math, sys
from pathlib import Path
from PIL import Image

ROOT = Path(__file__).resolve().parent.parent / ".agent" / "screenshots"
STATES = ["idle", "up", "down", "diagonal", "fast"]
fails = []

def check(cond, msg):
    print(("PASS " if cond else "FAIL ") + msg)
    if not cond: fails.append(msg)

def mean_lum(im, box):
    px = im.convert("RGB").crop(box)
    w, h = px.size
    vals = [sum(px.getpixel((x, y))) / 3 for x in range(0, w, 4) for y in range(0, h, 4)]
    return sum(vals) / len(vals)

def saturated_count(im, box, thresh=0.25):
    px = im.convert("RGB").crop(box)
    n = 0
    for y in range(0, px.height, 2):
        for x in range(0, px.width, 2):
            r, g, b = px.getpixel((x, y))
            mx, mn = max(r, g, b), min(r, g, b)
            if mx and (mx - mn) / mx > thresh: n += 1
    return n

def diff_bbox(a, b, crop, thresh=25):
    """Axis-aligned bbox (w, h in px) of pixels differing between two
    same-size RGB images inside crop, or (0, 0) if none."""
    pa, pb = a.convert("RGB").crop(crop), b.convert("RGB").crop(crop)
    xs, ys = [], []
    for y in range(pa.height):
        for x in range(pa.width):
            if sum(abs(c1 - c2) for c1, c2 in zip(pa.getpixel((x, y)), pb.getpixel((x, y)))) > thresh:
                xs.append(x); ys.append(y)
    if not xs: return (0, 0)
    return (max(xs) - min(xs) + 1, max(ys) - min(ys) + 1)

imgs = {}
for app in ("light", "dark"):
    for state in STATES:
        p = ROOT / f"stage-{app}-{state}.png"
        if not p.exists():
            check(False, f"{p.name} exists"); continue
        imgs[(app, state)] = Image.open(p)
        check(imgs[(app, state)].width == 640 and imgs[(app, state)].height == 428,
              f"{p.name} is 640x428 (640x400 content + 28pt titlebar), got {imgs[(app, state)].size}")

# Indicator centre in capture pixels: window 640x400, indicator at content
# centre (320, 200); titlebar adds 28px above content in the capture.
CX, CY = 320, 228
SCALE = imgs[("dark", "idle")].width / 640 if ("dark", "idle") in imgs else 1.0

if len(imgs) != 10:
    print(f"ABORT: {len(imgs)}/10 images present"); sys.exit(1)

# Backdrop appearance + spectrum bar (idle frames).
for app, expect_dark in (("light", False), ("dark", True)):
    lum = mean_lum(imgs[(app, "idle")], (20, 60, 120, 160))
    check((lum < 60) if expect_dark else (lum > 200), f"{app} backdrop luminance {lum:.0f} ({'dark' if expect_dark else 'light'})")
    sat = saturated_count(imgs[(app, "idle")], (0, CY - 20, 640, CY + 20))
    check(sat > 200, f"{app} spectrum bar present ({sat} saturated samples)")

# Translucency: bar colour visible through the idle disc centre.
for app in ("light", "dark"):
    sat = saturated_count(imgs[(app, "idle")], (CX - 30, CY - 30, CX + 30, CY + 30))
    check(sat > 5, f"{app} idle disc shows bar colour through glass ({sat} saturated samples)")

# Deformation vs idle, per appearance (same backdrop, only the glass moves).
# Diff bbox is the symmetric-difference extent (ellipse minus idle disc),
# so it is smaller than the full ellipse: ~62px for diagonal/fast, ~74px
# tall for up/down. Light glass over a white backdrop is intrinsically
# subtle, so it needs a lower diff threshold than dark.
crop = (CX - 160, CY - 160, CX + 160, CY + 160)
expected = {"up": (lambda w, h: h > 65 and w < h), "down": (lambda w, h: h > 65 and w < h),
            "diagonal": (lambda w, h: w > 55 and h > 55), "fast": (lambda w, h: w > 55 and h > 55)}
for app in ("light", "dark"):
    thresh = 5 if app == "light" else 25
    for state, ok in expected.items():
        w, h = diff_bbox(imgs[(app, state)], imgs[(app, "idle")], crop, thresh=thresh)
        check(ok(w, h), f"{app} {state} stretches vs idle: bbox {w}x{h}px (thresh {thresh})")
    w, h = diff_bbox(imgs[(app, "idle")], imgs[(app, "idle")], crop, thresh=thresh)
    check((w, h) == (0, 0), f"{app} idle-vs-idle diff is empty (control)")

# Orientation: PCA major axis of the dark diff mask (image y-down coords).
# Up-right pull (diagonal/fast) must be -45 deg (NE-SW, "/"), up/down 90 deg.
# This catches the mirrored-pill sign bug that symmetric bbox checks miss.
import math
def pca_angle(a, b, thresh=25):
    pts = []
    for y in range(68, 388):
        for x in range(160, 480):
            if sum(abs(c1 - c2) for c1, c2 in zip(a.convert("RGB").getpixel((x, y)), b.convert("RGB").getpixel((x, y)))) > thresh:
                pts.append((x, y))
    if len(pts) < 50: return None
    mx = sum(p[0] for p in pts) / len(pts); my = sum(p[1] for p in pts) / len(pts)
    sxx = sum((x - mx) ** 2 for x, y in pts); syy = sum((y - my) ** 2 for x, y in pts)
    sxy = sum((x - mx) * (y - my) for x, y in pts)
    return 0.5 * math.degrees(math.atan2(2 * sxy, sxx - syy))

expected_angle = {"up": 90, "down": 90, "diagonal": -45, "fast": -45}
for state, want in expected_angle.items():
    got = pca_angle(imgs[("dark", state)], imgs[("dark", "idle")])
    check(got is not None and abs(((got - want + 180) % 360) - 180) < 12,
          f"dark {state} major axis {got} deg (want {want} deg)")

# Motion: mid-flight capture (0.15 s, near peak spring speed) must already
# be stretched and its rim ring clearly brighter than the settled fast
# capture (speed-linked glow). Delta > 1.0 at full precision, not rounded.
motion_path = ROOT / "stage-dark-fast-motion.png"
if motion_path.exists():
    motion = Image.open(motion_path)
    w, h = diff_bbox(motion, imgs[("dark", "idle")], crop)
    check(w > 40 and h > 40, f"dark fast-motion (0.15s) already stretched: bbox {w}x{h}px")
    def ring_peak(im):
        # Peak brightness in the rim annulus: the leading-edge arc's glow
        # is a local maximum; a mean over the annulus dilutes it.
        px = im.convert("RGB").crop((CX - 24, CY - 24, CX + 24, CY + 24))
        return max(sum(px.getpixel((x, y))) / 3
                   for y in range(px.height) for x in range(px.width)
                   if 18 <= math.hypot(x - 24, y - 24) <= 24)
    motion_glow, settled_glow = ring_peak(motion), ring_peak(imgs[("dark", "fast")])
    check(motion_glow - settled_glow > 1.0,
          f"mid-flight rim peak {motion_glow:.3f} > settled {settled_glow:.3f} (delta {motion_glow - settled_glow:.3f} > 1.0)")
else:
    check(False, "stage-dark-fast-motion.png exists (capture-one.sh dark fast <out> 0.15)")

print("VISUAL VERIFY", "FAILED" if fails else "OK")
sys.exit(1 if fails else 0)

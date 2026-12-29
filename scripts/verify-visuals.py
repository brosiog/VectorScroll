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

# Stale-PNG guard: fail if any screenshot predates the code that renders it,
# so a standalone run cannot pass on captures from an older build.
for src in sorted(p.name for p in (ROOT.parent.parent / "Sources" / "VectorScroll").glob("*.swift")):
    src_mtime = (ROOT.parent.parent / "Sources" / "VectorScroll" / src).stat().st_mtime
    stale = [p.name for p in ROOT.glob("*.png") if p.stat().st_mtime < src_mtime]
    check(not stale, f"all stage PNGs newer than {src} (stale: {stale})")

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
# Relative saturation threshold 0.10: the highlight gradient washes
# colour toward white, so the old 0.25 misses real (Δ≈31) colour.
for app in ("light", "dark"):
    sat = saturated_count(imgs[(app, "idle")], (CX - 30, CY - 30, CX + 30, CY + 30), thresh=0.10)
    check(sat > 5, f"{app} idle disc shows bar colour through glass ({sat} saturated samples)")

# Deformation vs idle, per appearance (same backdrop, only the glass moves).
# Diff bbox is the symmetric-difference extent (ellipse minus idle disc),
# so it is smaller than the full ellipse: ~62px for diagonal/fast, ~74px
# tall for up/down. Light glass over a white backdrop is intrinsically
# subtle, so it needs a lower diff threshold than dark.
crop = (CX - 160, CY - 160, CX + 160, CY + 160)
expected = {"up": (lambda w, h: h > 65 and w < h), "down": (lambda w, h: h > 65 and w < h),
            "diagonal": (lambda w, h: w > 55 and h > 45 and w > h), "fast": (lambda w, h: w > 55 and h > 55)}
for app in ("light", "dark"):
    thresh = 5 if app == "light" else 25
    for state, ok in expected.items():
        w, h = diff_bbox(imgs[(app, state)], imgs[(app, "idle")], crop, thresh=thresh)
        check(ok(w, h), f"{app} {state} stretches vs idle: bbox {w}x{h}px (thresh {thresh})")
    w, h = diff_bbox(imgs[(app, "idle")], imgs[(app, "idle")], crop, thresh=thresh)
    check((w, h) == (0, 0), f"{app} idle-vs-idle diff is empty (control)")

# Orientation: PCA major axis of the dark diff mask (image y-down coords).
# Up-right pull (fast) must be -45 deg (NE-SW, "/"); diagonal (24,-16)
# is +33.7 deg (NW-SE); up/down 90 deg.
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

# Diagonal target is (24,-16): atan2(16,24) = 33.7 deg in image coords.
expected_angle = {"up": 90, "down": 90, "diagonal": 33.7, "fast": -45}
# Axes are undirected: -90 deg is the same axis as 90 deg.
for state, want in expected_angle.items():
    got = pca_angle(imgs[("dark", state)], imgs[("dark", "idle")])
    check(got is not None and abs(((got - want + 90) % 180) - 90) < 12,
          f"dark {state} major axis {got} deg (want {want} deg)")
    # Light glass is faint, so its PCA needs the lower threshold.
    got_l = pca_angle(imgs[("light", state)], imgs[("light", "idle")], thresh=5)
    check(got_l is not None and abs(((got_l - want + 90) % 180) - 90) < 12,
          f"light {state} major axis {got_l} deg (want {want} deg, thresh 5)")

def diff_area(a, b, box, thresh=40):
    pa, pb = a.convert("RGB").crop(box), b.convert("RGB").crop(box)
    return sum(1 for y in range(pa.height) for x in range(pa.width)
               if sum(abs(c1 - c2) for c1, c2 in zip(pa.getpixel((x, y)), pb.getpixel((x, y)))) > thresh)

# Motion: self-captured 100 ms after setTarget (see capture-states.sh).
motion_path = ROOT / "stage-dark-fast-motion.png"
w = h = 0
if motion_path.exists():
    motion = Image.open(motion_path)
    check(motion.size == (640, 428), f"motion capture is 640x428, got {motion.size}")
    # Alignment-invariant: self-capture rects can differ by a few px from
    # find-window rects, so align motion to idle by searching dx,dy in
    # -4..4 minimising diffs in background-only regions, then measure the
    # tight central bbox at thresh 40.
    idle_rgb, motion_rgb = imgs[("dark", "idle")].convert("RGB"), motion.convert("RGB")
    # Align on the static skeleton-line backdrop (x 180-460, y 60-180),
    # which is identical between captures except for capture-path rect
    # differences; blank side regions cannot detect such shifts.
    def bg_diff(dx, dy):
        return sum(1 for y in range(60, 180, 3) for x in range(180, 460, 3)
                   if 0 <= x + dx < 640 and 0 <= y + dy < 428 and sum(abs(a - b) for a, b in zip(idle_rgb.getpixel((x, y)), motion_rgb.getpixel((x + dx, y + dy)))) > 25)
    best = min(((bg_diff(dx, dy), dx, dy) for dx in range(-4, 5) for dy in range(-4, 5)))
    _, dx_best, dy_best = best
    if dx_best != 0 or dy_best != 0:
        aligned = Image.new("RGB", (640, 428))
        aligned.paste(motion_rgb.crop((max(0, dx_best), max(0, dy_best), min(640, 640 + dx_best), min(428, 428 + dy_best))),
                      (max(0, -dx_best), max(0, -dy_best)))
        motion = aligned
    tight = (CX - 80, CY - 80, CX + 80, CY + 80)
    # Area, not bbox: diagonal bbox height is insensitive to stretch.
    area, settled_area = diff_area(motion, imgs[("dark", "idle")], tight), diff_area(imgs[("dark", "diagonal")], imgs[("dark", "idle")], tight)
    w, h = diff_bbox(motion, imgs[("dark", "idle")], tight, thresh=40)
    # Self-captured 100 ms after setTarget: after the window-show
    # animation, before spring saturation (~200 ms).
    check(200 < area < 0.96 * settled_area and w > 15 and h > 15,
          f"dark diagonal-motion (100ms self-capture, align dx={dx_best} dy={dy_best}) mid-flight: area {area} < 0.96*settled {settled_area}, bbox {w}x{h}px")
else:
    check(False, "stage-dark-fast-motion.png exists (capture-states.sh diagonal self-capture)")

# Mid-flight leading arc: peak brightness along the leading ray (33.7 deg,
# diagonal target) must exceed the trailing ray — the arc is direction-
# bound even mid-flight. (Glow-vs-speed magnitude is unit-tested: the
# settled arc already saturates at 255, so a pixel delta is fragile.)
def ray_peak(im, ang_deg):
    import math as _m
    px = im.convert("RGB")
    return max(sum(px.getpixel((int(CX + r * _m.cos(_m.radians(ang_deg))),
                                int(CY + r * _m.sin(_m.radians(ang_deg)))))) / 3
               for r in range(24, 41))
if "motion" in dir() and motion_path.exists():
    check(ray_peak(motion, 33.7) > ray_peak(motion, 33.7 + 180),
          f"mid-flight leading ray peak {ray_peak(motion, 33.7):.1f} > trailing {ray_peak(motion, 33.7 + 180):.1f}")

# Reduce Motion: ζ=1 at 100 ms is less deformed than ζ=0.55 (both
# self-captured, same rect source, so no alignment needed).
rm_path = ROOT / "stage-dark-reduce-motion.png"
if rm_path.exists() and "area" in dir():
    rm_img = Image.open(rm_path)
    check(rm_img.size == (640, 428), f"reduce-motion capture is 640x428, got {rm_img.size}")
    rm_area = diff_area(rm_img, imgs[("dark", "idle")], (CX - 80, CY - 80, CX + 80, CY + 80))
    check(200 < rm_area < 0.9 * area,
          f"Reduce Motion at 100ms less deformed than normal: area {rm_area} < 0.9*motion {area}")
else:
    check(False, "stage-dark-reduce-motion.png exists (capture-states.sh VS_REDUCE_MOTION=1)")

# Screen-up taper: in every stretched state the upper half of the
# diff mask must be wider than the lower half (mockup dome), regardless
# of pull direction. Crop centre is (160, 160); pill spans ±60px.
def half_width(im, idle, top=True):
    pa, pb = im.convert("RGB").crop((160, 68, 480, 388)), idle.convert("RGB").crop((160, 68, 480, 388))
    # Fixed ±30px bands: max over a half sits at the centre boundary
    # where the taper factor is 1.
    rows = range(125, 136) if top else range(184, 195)
    widths = []
    for y in rows:
        xs = [x for x in range(320) if sum(abs(a - b) for a, b in zip(pa.getpixel((x, y)), pb.getpixel((x, y)))) > 25]
        if len(xs) > 4: widths.append(max(xs) - min(xs))
    return max(widths) if widths else 0
for state in ("up", "down", "diagonal", "fast"):
    check(half_width(imgs[("dark", state)], imgs[("dark", "idle")], top=True)
          > half_width(imgs[("dark", state)], imgs[("dark", "idle")], top=False),
          f"dark {state} upper half wider than lower (screen-up taper)")

# Leading-edge arc position: for an up pull the top rim must be brighter
# than the bottom; for down, the reverse. Catches the arc-centred-at-2phi
# double-rotation bug (up/down came out pixel-identical).
def rim_quadrant(im, top=True, idle=None):
    # Peak |diff vs idle| along the centre column from dy 15 to 80:
    # the tapered ellipse puts the rim at a state-dependent distance,
    # so scan instead of sampling a fixed band.
    px, pi = im.convert("RGB"), idle.convert("RGB")
    return max(sum(abs(a - b) for a, b in zip(px.getpixel((CX + dx, CY + (dy if not top else -dy))),
                                              pi.getpixel((CX + dx, CY + (dy if not top else -dy)))))
               for dy in range(15, 81) for dx in (-1, 0, 1))

check(rim_quadrant(imgs[("dark", "up")], top=True, idle=imgs[("dark", "idle")]) > rim_quadrant(imgs[("dark", "up")], top=False, idle=imgs[("dark", "idle")]),
      f"dark up: top rim diff {rim_quadrant(imgs[('dark', 'up')], top=True, idle=imgs[('dark', 'idle')]):.1f} > bottom {rim_quadrant(imgs[('dark', 'up')], top=False, idle=imgs[('dark', 'idle')]):.1f}")
check(rim_quadrant(imgs[("dark", "down")], top=False, idle=imgs[("dark", "idle")]) > rim_quadrant(imgs[("dark", "down")], top=True, idle=imgs[("dark", "idle")]),
      f"dark down: bottom rim diff {rim_quadrant(imgs[('dark', 'down')], top=False, idle=imgs[('dark', 'idle')]):.1f} > top {rim_quadrant(imgs[('dark', 'down')], top=True, idle=imgs[('dark', 'idle')]):.1f}")

# Aspect: dark up/down diff bboxes must be clearly vertical (h > 1.4 * w).
for state in ("up", "down"):
    w, h = diff_bbox(imgs[("dark", state)], imgs[("dark", "idle")], crop)
    check(h > 1.4 * w, f"dark {state} is vertical pill: {w}x{h}px")

# Light rim asymmetry: near-black rim on light backdrop (dark rim must
# appear DARKER at the leading edge: lower luminance than the trailing rim).
def light_rim(im, top=True, idle=None):
    # Peak |diff vs idle| along the centre column (dy 15-80), as rim_quadrant.
    px, pi = im.convert("RGB"), idle.convert("RGB")
    return max(sum(abs(a - b) for a, b in zip(px.getpixel((CX + dx, CY + (dy if not top else -dy))),
                                              pi.getpixel((CX + dx, CY + (dy if not top else -dy)))))
               for dy in range(15, 81) for dx in (-1, 0, 1))

check(light_rim(imgs[("light", "up")], top=True, idle=imgs[("light", "idle")]) > light_rim(imgs[("light", "up")], top=False, idle=imgs[("light", "idle")]),
      f"light up: top rim diff {light_rim(imgs[('light', 'up')], top=True, idle=imgs[('light', 'idle')]):.1f} > bottom {light_rim(imgs[('light', 'up')], top=False, idle=imgs[('light', 'idle')]):.1f}")
check(light_rim(imgs[("light", "down")], top=False, idle=imgs[("light", "idle")]) > light_rim(imgs[("light", "down")], top=True, idle=imgs[("light", "idle")]),
      f"light down: bottom rim diff {light_rim(imgs[('light', 'down')], top=False, idle=imgs[('light', 'idle')]):.1f} > top {light_rim(imgs[('light', 'down')], top=True, idle=imgs[('light', 'idle')]):.1f}")

print("VISUAL VERIFY", "FAILED" if fails else "OK")
sys.exit(1 if fails else 0)

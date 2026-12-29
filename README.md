# Vector Scroll

Middle-button vector (rubber-band) scrolling for macOS, in the style of
Smart Scroll's Vector Scroll and Windows/Firefox autoscroll:

- Middle-click, then move the pointer away from the anchor. The farther you
  move, the faster the window under the pointer scrolls.
- Scrolls vertically **and** horizontally from the same gesture.
- **Toggle** mode (default): click once to start; any mouse button or any key
  stops it. The stop-click is swallowed, so it never activates a link.
- **Hold** mode: scrolls only while the middle button is held.
- A plain middle-click that never leaves the dead zone is replayed to the app,
  so opening links in new tabs keeps working.
- Sensitivity: independent vertical and horizontal sliders (25%–400%), a
  per-axis dead zone (0–30 pt), and independent reverse toggles.
- Anchor indicator at the start point, launch-at-login, menu-bar access.

## Build & run

Requires Swift 6 / Xcode Command Line Tools, macOS 14+.

```sh
swift test              # scroll-velocity math
./scripts/build-app.sh  # builds dist/VectorScroll.app (ad-hoc signed)
open dist/VectorScroll.app
```

## Permissions

Grant both, then relaunch:

1. **Accessibility** — posting scroll events into other apps.
2. **Input Monitoring** — seeing the middle button and stop gestures.

The Settings window has deep links to both panes and shows live status.
Without Input Monitoring the filtering event tap cannot be created; the app
still opens and reports the problem instead of failing silently.

## Hidden verification modes

```sh
VectorScroll --diagnose      # prints accessibility trust + tap creation, exits
VectorScroll --probe-scroll  # posts a real scroll into a test NSScrollView
                             # via the production injector, prints origins
```

`--diagnose` works from the bare binary. `--probe-scroll` only activates when
launched with `open -a … --args --probe-scroll` from a copy without
`LSUIElement` (a menu-bar agent cannot become key). It posts at the test
window's actual centre (Cocoa → CG conversion); on a normal desktop the
probe shows the origin move on both axes.

## Notes

- Scroll injection uses `CGEvent(scrollWheelEvent2Source:units:.pixel …)`
  posted to `.cgSessionEventTap`, deltas in Cocoa coordinates
  (pointer up → positive `wheel1`, pointer right → negative `wheel2`).
- Injected events carry an `eventSourceUserData` marker so the event tap
  passes its own events through untouched.
- Settings persist to `UserDefaults` on every change; no Apply step.

## Liquid Glass indicator & verification

The anchor indicator is a real `NSGlassEffectView` (macOS 26+): `.regular`
style, `tintColor = nil` (follows System Settings > Liquid Glass /
Reduce Transparency). A spring-damper
(`LiquidSpring`) drives deformation via the glass's mask ellipse toward
the pointer — disc at idle, ~1.94:1 pill at saturation — with rim
brightening on the leading edge. Note: `NSGlassEffectView` composites its
surface from its view bounds; layer affine transforms (on the glass or
ancestors) only warp the already-rendered surface, and resizing the
frame shards it — no public API deforms the refraction field (verified
empirically by `scripts/probe-glass-transform.sh`), so the pill is
produced by clipping the real glass surface with a rotated ellipse
mask; the glass itself still refracts the backdrop inside the clip. Reduce Motion
switches the spring to critical damping. Settings uses the system grouped
Form (no hand-applied glass in the content layer, per HIG).
By default on macOS 26 and later, the indicator is an AppKit
`NSGlassEffectView` (`.clear`, capsule `cornerRadius`) as the floating
panel's `contentView`. The panel is non-opaque and click-through
(`ignoresMouseEvents`), and becomes the key window on engage and resigns
on release: macOS renders clear, refractive glass only in a key window —
a non-key panel gets an opaque frost slab (measured sharpness ratio
0.02 vs 0.35 key). The spring stretches the capsule anisotropically
(axis-aligned bounding box of the rotated ellipse); taper and rotation
are not expressible with a standard shape. Reduce Motion uses critical
damping. Reduce Transparency and older systems use an opaque,
appearance-aware fallback. No ScreenCaptureKit / Screen Recording
permission is used. The floating indicator and the stage share this
renderer.

Run `scripts/probe-glass-transform.sh` to compare a bare 12-point grid
with the native idle and stretched surfaces. The probe tracks a vertical
line near the shoulder and centre of the lens. Set `VS_FLOATING=1` with
`--show-stage` to exercise the actual overlay above the sample window.

Verify empirically (no eyeballing):

```sh
scripts/ralph-local.sh  # swift test + capture 10 stage states + pixel asserts + tint check
scripts/capture-states.sh   # light/dark x idle/up/down/diagonal/fast -> .agent/screenshots/
python3 scripts/verify-visuals.py
scripts/verify-tint.sh      # NSGlassTintAmount 0 vs 100 must change disc luminance
VectorScroll --show-stage dark fast   # mockup backdrop + real indicator, 5 s
```

Ralph-loop adaptation: upstream `ralph.sh` needs Docker Sandboxes;
`scripts/ralph-local.sh` + `.agent/` (PRD, tasks.json, PROMPT.md, logs)
run the same one-task/promise/commit loop natively.

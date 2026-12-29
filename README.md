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

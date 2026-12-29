#!/bin/bash
# Capture all 10 mockup states into .agent/screenshots/.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --product VectorScroll >/dev/null
BIN=".build/release/VectorScroll"
mkdir -p .agent/screenshots
for appearance in light dark; do
    for state in idle up down diagonal fast; do
        scripts/capture-one.sh "$appearance" "$state" ".agent/screenshots/stage-$appearance-$state.png"
    done
done
# Mid-flight shot: the stage screenshots itself 100 ms after setTarget —
# external capture cannot beat WindowServer lag vs the ~0.3 s settle.
# 100 ms on the diagonal target (24,-16): after the window-show animation
# (~40 ms captures it) but before spring saturation (~200 ms).
"$BIN" --show-stage dark diagonal --self-capture ".agent/screenshots/stage-dark-fast-motion.png" 100
for _ in $(seq 1 50); do [ -f ".agent/screenshots/stage-dark-fast-motion.png" ] && break; sleep 0.1; done
# Reduce Motion: critical damping (ζ=1) is slower at 120 ms than ζ=0.55.
VS_REDUCE_MOTION=1 "$BIN" --show-stage dark diagonal --self-capture ".agent/screenshots/stage-dark-reduce-motion.png" 100
for _ in $(seq 1 50); do [ -f ".agent/screenshots/stage-dark-reduce-motion.png" ] && break; sleep 0.1; done
echo "captured 10 stage PNGs + motion shot"

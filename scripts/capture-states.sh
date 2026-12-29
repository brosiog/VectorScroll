#!/bin/bash
# Capture all 10 mockup states into .agent/screenshots/.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --product VectorScroll >/dev/null
mkdir -p .agent/screenshots
for appearance in light dark; do
    for state in idle up down diagonal fast; do
        scripts/capture-one.sh "$appearance" "$state" ".agent/screenshots/stage-$appearance-$state.png"
    done
done
# Mid-flight shot (0.15 s) for the speed-linked rim-glow assertion.
scripts/capture-one.sh dark fast ".agent/screenshots/stage-dark-fast-motion.png" 0.15
echo "captured 10 stage PNGs + motion shot"

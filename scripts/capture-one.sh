#!/bin/bash
# Capture one stage state. Usage: capture-one.sh <appearance> <state> <out.png>
# Launches the release binary, polls for its titled window, waits for the
# spring to settle (2.5 s), screencaptures exactly the window rect, kills it.
set -euo pipefail
cd "$(dirname "$0")/.."
APPEARANCE="$1"; STATE="$2"; OUT="$3"
BIN=".build/release/VectorScroll"
[ -x "$BIN" ] || swift build -c release --product VectorScroll >/dev/null

"$BIN" --show-stage "$APPEARANCE" "$STATE" &
PID=$!
trap 'kill $PID 2>/dev/null || true' EXIT
RECT=""
for _ in $(seq 1 40); do
    if RECT=$(scripts/find-window "VectorScroll Stage - $APPEARANCE/$STATE" 2>/dev/null); then break; fi
    sleep 0.25
done
[ -n "$RECT" ] || { echo "window not found: $APPEARANCE/$STATE" >&2; exit 1; }
sleep 2.5
read -r X Y W H <<<"$RECT"
screencapture -x -R "$X,$Y,$W,$H" "$OUT"
kill $PID 2>/dev/null || true
trap - EXIT
wait $PID 2>/dev/null || true
echo "$OUT"

#!/bin/bash
# Capture one stage state. Usage: capture-one.sh <appearance> <state> <out.png> [settle-seconds]
# Launches the release binary, polls for its titled window, waits (default
# 2.5 s for the spring to settle; pass 0.35 for a mid-flight motion shot),
# screencaptures exactly the window rect, kills it.
set -euo pipefail
cd "$(dirname "$0")/.."
APPEARANCE="$1"; STATE="$2"; OUT="$3"; SETTLE="${4:-2.5}"
BIN=".build/release/VectorScroll"
# Rebuild if the binary predates any source (verify-tint/standalone runs
# must not test a stale build).
if [ ! -x "$BIN" ] || [ -n "$(find Sources -name '*.swift' -newer "$BIN" -print -quit)" ]; then
    swift build -c release --product VectorScroll >/dev/null
fi

MARKER="/tmp/vectorscroll-stage-$APPEARANCE-$STATE.ready"
rm -f "$MARKER"
"$BIN" --show-stage "$APPEARANCE" "$STATE" &
PID=$!
trap 'kill $PID 2>/dev/null || true' EXIT
# Wait for the ready marker (t=0 = setTarget), then find the window rect.
for _ in $(seq 1 200); do [ -f "$MARKER" ] && break; sleep 0.02; done
[ -f "$MARKER" ] || { echo "ready marker not written: $APPEARANCE/$STATE" >&2; exit 1; }
RECT=""
for _ in $(seq 1 40); do
    if RECT=$(scripts/find-window "VectorScroll Stage - $APPEARANCE/$STATE" 2>/dev/null); then
        read -r _rx _ry _rw _rh <<<"$RECT"
        # find-window can return "0 0 0 0" before the window has a rect.
        if [ "${_rw:-0}" -gt 0 ] && [ "${_rh:-0}" -gt 0 ]; then break; fi
    fi
    sleep 0.05
done
read -r _rx _ry _rw _rh <<<"$RECT"
[ "${_rw:-0}" -gt 0 ] || { echo "window rect never valid: $APPEARANCE/$STATE" >&2; exit 1; }
sleep "$SETTLE"
read -r X Y W H <<<"$RECT"
screencapture -x -R "$X,$Y,$W,$H" "$OUT"
# Guard: a pre-layout rect (628x420 observed once) misaligns every pixel
# comparison. Retry once with a fresh rect if the capture is not 640x428.
if [ "$(python3 -c "from PIL import Image; print(Image.open('$OUT').size)" 2>/dev/null)" != "(640, 428)" ]; then
    sleep 0.2
    RECT=$(scripts/find-window "VectorScroll Stage - $APPEARANCE/$STATE" 2>/dev/null) || true
    if [ -n "$RECT" ]; then
        read -r X Y W H <<<"$RECT"
        screencapture -x -R "$X,$Y,$W,$H" "$OUT"
    fi
fi
kill $PID 2>/dev/null || true
trap - EXIT
wait $PID 2>/dev/null || true
echo "$OUT"

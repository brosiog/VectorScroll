#!/bin/bash
# Local Ralph gate: one task's verification. Usage: scripts/ralph-local.sh [task-id]
# Fails non-zero if any gate fails. Does not implement; the agent implements, then runs this.
set -euo pipefail
cd "$(dirname "$0")/.."
echo "== swift test =="; swift test
echo "== capture states =="; scripts/capture-states.sh
echo "== verify visuals =="; python3 scripts/verify-visuals.py
echo "== tint check =="; scripts/verify-tint.sh
echo "== glass deformation probe =="; scripts/probe-glass-transform.sh
echo "== reduce transparency check =="; scripts/verify-reduce-transparency.sh
echo "RALPH GATE OK (task ${1:-?})"

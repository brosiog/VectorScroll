> ONE TASK PER ITERATION — Pick highest-priority `passes:false` in @.agent/tasks.json, implement, verify with gates below, commit, output `<promise>TASK-{ID}:DONE</promise>`, STOP. All pass → `<promise>COMPLETE</promise>` and nothing else. Stuck after exhausting fixes → `<promise>BLOCKED:reason</promise>` or `<promise>DECIDE:question</promise>`.

# VectorScroll — Liquid Glass Scroll Indicator (macOS 27 HIG)

Adapted from pageai-pro/ralph-loop. Upstream `ralph.sh` runs an agent CLI inside Docker Sandboxes (`sbx`); that runtime is unavailable here (omp agent, native macOS, no sbx login). `scripts/ralph-local.sh` is the local equivalent: same one-task contract, promise tags, LOG.md, commit-per-task, and a hard visual gate (swift test + stage captures + pixel assertions) instead of Playwright.

## Gates (every task, before promise)
1. `swift test` — all suites pass.
2. `scripts/capture-states.sh` — light/dark × idle/up/down/diagonal/fast stage PNGs in `.agent/screenshots/`.
3. `python3 scripts/verify-visuals.py` — pixel assertions pass (stretch geometry, dark/light separation, non-blank).
4. Log entry → `.agent/logs/LOG.md` (newest first, with screenshot paths).

## Hard visual rules (non-negotiable)
- Real `NSGlassEffectView` (macOS 26+), `style = .regular`, `tintColor = nil` (follows System Settings Liquid Glass look / NSGlassTintAmount / Reduce Transparency), `effectIsInteractive = true` (macOS 27+). No hand-drawn fake glass where real glass applies.
- Liquid Glass only on the floating indicator (functional layer over content). Never in the Settings content layer; system Form controls adopt Liquid Glass automatically.
- Spring-damper physics (underdamped, overshoot, settle), critically damped when Reduce Motion is on. No linear lerp.
- No hardcoded light/dark indicator colors; glass + system appearance adapt. Stage harness forces appearance only for capture determinism.

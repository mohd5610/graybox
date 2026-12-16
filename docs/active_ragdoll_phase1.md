# Graybox active ragdoll experiment

This is an **opt-in prototype**, not a completed or validated locomotion system. Existing falling, shooting and get-up code stays unchanged. The controller is intentionally separate so the current feel of falling is preserved.

## Try it

Add `scripts/active_ragdoll.gd` as a child node script on a Person instance. Enable its `enabled` export, then call `set_move(Vector3(0,0,-1))` or `set_move(Vector3(0,0,-1), true)` for running. Do not enable it on every dummy until physics stability has been measured.

Run `godot --headless --path . -s res://tools/active_ragdoll_bench.gd` to print a basic six-second smoke benchmark. A real acceptance test still needs joint limit, penetration, settle, fall/recovery and FPS metrics.

## Known gaps

- The original Person uses cone-twist joints; this controller is a starting point for a true active ragdoll, not a solved gait.
- Feet are not yet planted using raycasts or contact constraints; walking can slip or fall.
- The controller falls back to Person's existing knockdown/get-up routine.
- Balance, bracing and gait gains are provisional and must be tuned from actual Godot results.
- No Godot execution was available in the GitHub connector, so this commit is untested.

## Next benchmark gates

1. No script errors or NaNs.
2. Upright 10-second idle without runaway angular velocity.
3. Walk/run without floor penetration or unbounded spin.
4. Recover from lateral perturbation and report time-to-stand.
5. Compare 1, 5 and 20 dummies at fixed physics FPS.

## Rifle ADS integration plan

The repository already has an AKM FBX viewmodel in `scripts/player.gd`. Next, add a right-mouse `aim` input action, smoothly interpolate `gun_root.position` between its current `GUN_BASE` and an iron-sight aligned pose, narrow camera FOV while aiming, and reduce spread. Keep this as a separate change to avoid modifying a working rifle before visual alignment is verified.

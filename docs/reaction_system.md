# Mohdk Sandbox: procedural dummy reactions (experimental)

This branch adds a **torque-driven reaction system** for the 540 addressable reaction
scenarios (15 body parts x 4 intensities x 3 directions x 3 styles). The catalog is
generated data, but the **first 12 scenarios are hand-authored** in
`scripts/dummy_reactions.gd` (`DESIGNED`); the other 528 fall back to the older
procedural track formulas and are **not** hand-tuned or visually approved.

## Runtime implementation

- `scripts/dummy_reactions.gd`
  - 540 scenario IDs, deterministic lookup and `build_designed(id)`.
  - 12 hand-authored tracks with an impact, follow-through/guard and recovery tail.
  - Tracks are local joint rotations in degrees relative to the rest pose
    `[time, Vector3(pitch_x, twist_y, roll_z)]`; every track ends at rest.
  - Recovery tails are slightly compressed so rest is targeted before the nominal
    duration; the controller still allows a short settling window.
- `scripts/reaction_controller.gd` (child `ReactionController` of `person.gd`)
  - PD orientation tracking with per-joint angular acceleration limits, applied as
    `apply_torque` (no transform teleports).
  - Targets are joint-local relative to the parent's **actual** orientation, so parent
    lag does not cascade into children.
  - Gravity compensation: own-body feed-forward for limbs/torso; the standing pelvis
    gets full unfrozen-subtree weight support about whichever hip is still planted.
  - Soft elbow/knee hinge limit torques and anatomical offset clamps.
  - Detached/destroyed/frozen parts are never driven. Death, ragdoll/knockdown and
    active-ragdoll ownership cancel the reaction and leave the bodies to existing
    physics.
  - Completion waits for local error and global rest error to settle, with an extra
    timeout, then freezes the involved parts at the current pose.
  - Persistent injury state holds a protective pose for 3-9 s depending on severity;
    very light damage (`severity < 0.25`) only scales down movement and does not pin a
    hold. Holds resume after standing up and are cancelled on knockdown/death.
- `scripts/person.gd`
  - Creates the controller in `_ready()`.
  - `take_hit` -> `_stagger` selects a style and plan, starts the controller, and keeps
    the hit impulse small so the torque controller owns the motion.
  - `play_reaction(id)` plays the 12 authored scenarios; the critical head case still
    goes through the real hit/ragdoll pipeline.
  - `_collapse` / `_knockdown` cancel the controller; `_stand_up` resumes holds.
  - Existing drop/ragdoll/knockdown/death/getup code remains the owner of those
    states; dead dummies stay limp.

## Verification tools and results

```bash
# 12 authored scenarios (headless, fixed 60 Hz)
godot --headless --path . --fixed-fps 60 res://tools/human_reaction_bench.tscn
# catalog integrity (540 cases)
godot --headless --path . -s res://tools/reaction_bench.gd
# existing regression smoke test
godot --headless --fixed-fps 60 -- --smoke
# visual contact sheets (needs a display; writes 12 PNGs)
godot --path . --audio-driver Dummy --resolution 360x360 --fixed-fps 60 \
  res://tools/reaction_visual_check.tscn -- /tmp/reaction_visual
```

Latest local results (Linux, Godot 4.8, fixed 60 Hz):

- `REACTION_BENCH_RESULT designed=12 failures=0` — all 12 complete, stable checks pass
  (hinge violation <= 12 deg, anatomical excess <= 25 deg, max angular velocity
  <= 1400 deg/s, max tilt <= 55 deg) and rest error <= 12 deg. Worst rest errors are
  borderline: `upperarm_l:light:front:flinch` 11.4 deg and
  `thigh_l:medium:front:flinch` 11.5 deg.
- `REACTION_BENCH_PERF dummies=6 frames=89 avg_frame_ms=0.76`.
- `REACTION_BENCH cases=540 expected=540 invalid=0`.
- `SMOKE RESULT: PASS (0 failures)`.

### Visual inspection status

All 12 authored scenarios were rendered into contact sheets with four camera angles
(front, 55 deg, side 95 deg, rear quarter 145 deg) at 20 %, 48 % and 82 % of plan
duration using `tools/reaction_visual_check.gd`. The sheets were reviewed as static
frames, not as slow-motion or normal-speed recordings:

- Arm/torso/leg guards read as visible protective arm raises, torso pitch/lean and
  stance shifts; no gross clipping or detached parts appeared in the sampled views.
- `head:critical:back:guard` shows the real gore/ragdoll collapse and exits dead, with
  no impossible conscious pose.
- The light distal reactions (`hand_r` recover, `foot_l` recover) and light head/pelvis
  motions are subtle in full-body sheets; they are physically small motions rather than
  obvious animations.
- Guard poses look somewhat stiff/forward-held with palms up rather than a tight,
  naturalistic high guard. This is an artistic-quality limitation, not a physics
  failure.
- Persistent injury holds were checked by the benchmark's `injury_hold` state/pose
  transitions, not separately reviewed in the visual sheets.
- The 528 procedural fallback scenarios were **not** visually reviewed or benchmarked
  individually.

Other limitations: the PD gains and settle thresholds were tuned empirically at 60 Hz
and are sensitive (the near-12 deg rest errors leave little margin); there is no
active full-body balance controller, so support comes from keeping the unaffected leg
planted and supporting the pelvis about that hip. Web export was not rebuilt in this
pass; the changed scripts use no platform-specific APIs.

**Status:** first 12 scenarios implemented, benchmarked and visually sampled; not
production-ready animation polish. Do not describe the catalog as 540 finished
animations or merge untested changes into main.

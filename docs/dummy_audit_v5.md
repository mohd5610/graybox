# Dummy audit v5 — physics, reactions, wounds

This pass audited the existing dummy systems before adding anything, then fixed
what the audit proved broken. Every number below comes from a tool in `tools/`
that can be re-run.

## How to reproduce

```
# reaction quality (540 plans, anatomy, snap, scaling, interruption)
godot --headless --path . res://tools/reaction_audit.tscn

# gameplay behaviour
godot --headless --path . --fixed-fps 60 -- --smoke
godot --headless --path . -s res://tools/reaction_bench.gd
godot --headless --path . res://tools/balance_bench.tscn -- 1 push
godot --headless --path . res://tools/balance_bench.tscn -- 1 walk
godot --headless --path . res://tools/human_motion_bench.tscn -- 7
godot --headless --path . res://tools/joint_limit_check.tscn

# bullet holes, rendered close up (PNG frames)
xvfb-run godot --path . --audio-driver Dummy --rendering-driver opengl3 \
  --resolution 1280x720 --write-movie /tmp/wound/f.png --fixed-fps 30 -- --woundcheck
```

## Reaction library: measured before and after

540 plans = 15 body parts × 4 intensities × 3 directions × 3 styles. Twelve are
hand-authored, 528 are procedural.

| Check | Before | After | Gate |
| --- | --- | --- | --- |
| Joints past anatomical range | 68 plans (worst 34°) | 0 | pass |
| Single-frame snap | 0 | 0 | pass |
| Motion left at the end of a plan | 0 | 0 | pass |
| Intensity ladder broken | 8 / 135 families | 0 | pass |
| Impulse ladder broken | 10 / 135 families | 4 | known |
| Direction indistinguishable | 1 / 60 | 1 / 60 | known |
| Style indistinguishable | 9 / 60 | 13 / 60 | regressed |
| Struck part peaks after torso | 1 / 505 | 1 / 505 | known |
| Interruption jump vs own motion | 7.60× (53.2° in one frame) | 2.13× | pass |

### What was actually wrong

1. **The procedural generator had one sign convention for every joint.** A
   forearm or shin hit asked for negative X rotation, which for an elbow or knee
   is past the mechanical stop. The clamp then flattened the whole response, so
   a hit on the forearm barely moved anything. Elbows and knees now fold the way
   they physically can, and the upper arm / hip takes the recoil.
2. **The "back" direction flipped every joint on X**, including the one-way
   hinges, which re-broke the elbow and knee. Hinges now keep their fold
   direction on a back hit and simply fold less.
3. **Nothing kept authored keys inside the joint ranges.** `_fit_tracks` clamps
   every authored key to `body_joints.gd` at build time, so the motion that
   plays is the motion that was authored instead of a silently truncated one.
4. **Hand-authored plans sat off the intensity ladder.** For eight families a
   designed "light" reaction out-swung the procedural "heavy" one for the same
   body part — a light hit visibly threw the body further than a heavy one.
   Designed plans keep their hand-authored shape and timing but are capped at
   the procedural amplitude for the same part, intensity, direction and style.
   Nothing was made louder.
5. **A new hit replaced the running reaction outright.** The body jumped to a
   different pose in one frame: worst case 53.2° in a single frame at
   `shin_r:heavy:side:guard + upperarm_r:heavy:side:guard`, 7.6× that plan's own
   fastest motion. `body_animator.gd` now caches the last additive pose each
   update and fades it out over 0.16 s when a new plan arrives, so a second
   bullet bends the body instead of teleporting it. Worst case is now 2.1×.

## Wounds

The old wound was a dark sphere 2.6 cm across sitting proud of the skin. It is
now a surface-oriented hole: a shared 64×64 texture with a dark puncture, a torn
rim of raw meat and a blood soak that fades to nothing, laid flat on the part
along the hit normal and sized from damage (3.0 cm to 8.5 cm). Holes are
parented to the part they hit so they follow the ragdoll, capped at 40 per body
with the oldest recycled, and one texture and one quad mesh are shared by every
body.

Godot's `Decal` node is not usable here because the project runs the GL
Compatibility renderer, so this is a quad in surface space, the same approach
`fx.gd` uses for bullet holes in walls.

Entry holes only. Exit wounds are not implemented: the far surface point is
estimated from part thickness and can land outside the mesh, which would look
worse than not having them.

## Known limitations, measured not guessed

- **4 of 135 impulse ladders are still inverted.** The offenders are
  hand-authored plans whose rise time is deliberately slower than the procedural
  ones around them (`torso:back:flinch`, `pelvis:side:recover`,
  `upperarm_r:side:guard`, `forearm_l:front:guard`). Amplitude capping equalised
  peak size but not rise time. Fixing it means re-timing hand-authored keys,
  which needs visual review, so it is left visible in the audit rather than
  papered over.
- **Style differentiation regressed from 9 to 13 indistinguishable pairs** out of
  60. The elbow and knee fixes changed the guard shapes, which brought some
  guard/flinch pairs closer together. This is a real, if soft, regression.
- **One plan still peaks on a later frame than the torso**: `foot_l:light:front`
  recover, by 0.07 s. Borderline, not fixed.
- **No frame-rate sweep yet.** Phase 1 asks for stable physics across frame
  rates; the project is pinned to 60 physics ticks and Jolt's 12/4 solver steps,
  and that has not been re-measured at 30/120/144 fps.
- **Not visually approved per plan.** No human has watched all 540 reactions
  play. The gates measure anatomy, timing, scaling and continuity, not whether a
  given reaction looks right.
- **The reaction amplitude curve is conservative.** Procedural light hits move a
  joint by only a couple of degrees. That is consistent across the library but
  subtle on screen; raising it is a tuning pass that needs visual review.

## Test results this pass

All green, repeated runs:

- smoke: 8/8 runs pass, including the roll-onto-front case (previously flaky
  ~1 in 6) and the downed-body-is-not-frozen case
- reaction bench: 540 cases, 0 invalid
- reaction audit: plan gate pass, interruption gate pass
- balance bench push: pass (no falls below 1.2 m/s push, settlement 1.8–2.0 s)
- balance bench walk: pass (1.35 m/s walk, 3.0 m/s run, 0 falls)
- human motion bench: pass (get-up 24/24, 0 failures, 8/8 deaths)
- joint limit check: 0 of 46 cases out of range

## Roll-over fix

`_roll_tick` stopped its torque once the body passed the tipping point and
relied on gravity to finish the roll. Sometimes it stalled on its side until the
roll timed out, which is why the smoke suite failed about one run in six. The
trunk now keeps a mild turn past the tipping point and commits harder in the
last half second of the roll. 8 of 8 smoke runs completed the roll.

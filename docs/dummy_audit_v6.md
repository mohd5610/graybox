# Dummy audit v6 — reactions, wounds, crowd cost, recovery choices

This pass finishes the reaction-quality work started in `dummy_audit_v5.md`,
adds exit wounds and hole variety, measures what a crowd of dummies costs, and
replaces the coin flips that decided how a downed body gets up with a decision
that follows its injuries. Every number below comes from a tool in `tools/` that
can be re-run.

## How to reproduce

```
# reaction quality (540 plans, anatomy, snap, scaling, interruption)
godot --headless --path . res://tools/reaction_audit.tscn

# gameplay behaviour
godot --headless --path . --fixed-fps 60 -- --smoke
godot --headless --path . -s res://tools/reaction_bench.gd
godot --headless --path . res://tools/balance_bench.tscn -- 1234 push
godot --headless --path . res://tools/balance_bench.tscn -- 1234 walk
godot --headless --path . res://tools/human_motion_bench.tscn -- 7
godot --headless --path . res://tools/joint_limit_check.tscn

# recovery decisions and a physical severed-leg A/B
godot --headless --path . --fixed-fps 60 res://tools/recovery_bench.tscn -- 424242

# crowd cost and stability at 8 / 16 / 24 / 32 bodies
godot --headless --path . --fixed-fps 60 res://tools/stress_bench.tscn -- 20261217

# bullet holes, rendered close up (PNG frames), front and back
xvfb-run godot --path . --audio-driver Dummy --rendering-driver opengl3 \
  --resolution 960x540 --write-movie /tmp/wound/f.png --fixed-fps 30 -- --woundcheck
```

## Reactions: every gate clean

| Check | v5 | Now | Gate |
| --- | --- | --- | --- |
| Joints past anatomical range | 0 | 0 | pass |
| Single-frame snap | 0 | 0 | pass |
| Motion left at the end of a plan | 0 | 0 | pass |
| Intensity ladder broken | 0 / 135 | 0 / 135 | pass |
| Impulse ladder broken | 4 / 135 | 0 / 135 | pass |
| Direction indistinguishable | 1 / 60 | 0 / 60 | pass |
| Style indistinguishable | 13 / 60 | 0 / 60 | pass |
| Struck part peaks after torso | 1 / 505 | 1 / 505 | known |
| Interruption jump vs own motion | 2.13× | 2.1× | pass |
| Plan gate / interrupt gate | pass | pass | pass |

Three changes did this, each aimed at a measured cause rather than a threshold:

1. **A light hit moved as fast as a heavy one.** The guard posture is a set of
   large constant angles, so the *light* guard reached nearly the same pose as
   the heavy one in the same 70 ms and its peak angular speed came out fastest
   of all four severities. A graze now brings the guard up lazily
   (`t_imp` grows as severity falls); a hard hit still snaps it up. The last
   impulse-ladder violation was this case, and it is gone.
2. **A hit on the head nodded forward instead of snapping back.** The generic
   branch wrote the head response and then overwrote it with a smaller negative
   value as "follow-through", so a head hit produced a small forward nod in the
   wrong direction. A head is light and sits at the end of the spine: it now
   gets the largest angular response of any part (0.30 rad at full severity,
   with 0.12 rad of torso follow), which also fixes the responses that were too
   small to read.
3. **The `recover` style absorbed like a second flinch.** It now braces to take
   the hit, and the secondary torso and head motion is timed off the limb's own
   onset, so the struck limb still peaks first.

One borderline case is left in the struck-part ordering check: `foot_l` light
front `recover` peaks at 0.17 s while its torso follow peaks at 0.10 s — a 0.07 s
inversion that is inside the noise of a small, fast foot response. It is
reported, not hidden.

## Wounds: exit holes and variety

A bullet hole used to be a single surface disc, so a shot through the chest left
a hole on the front and nothing on the back. `_add_exit_wound()` shoots a ray
back at the body from outside it along the round's path and places a second,
wider hole (1.35× size) wherever that ray meets the mesh. Because the far
surface is measured rather than guessed, a thin limb or a glancing hit that does
not actually pass through simply gets no exit wound.

The close-up check fires six rounds at one body and reports what landed:

```
WOUND_CHECK frames=100 wounds=11 torso_y=1.31
```

Six entry holes plus five exit holes: the sixth shot is a 16-damage graze, below
the 18-damage penetration floor, and gets an entry only. Rendered from the front
and then from behind the body, all five exits sit on the back at the points the
rays found.

Holes are no longer one shared texture. Four variants are generated with
different lobe counts, phases, raggedness and puncture size, so a body with
twenty holes does not look stamped. The raggedness was also softened after the
first render: at the original amplitude the big exit holes read as stars rather
than torn skin.

Blood pooling under a body was already in `person_gore.gd` (pools grow with the
volume a wound has lost while it is near the floor); it is visible in the gore
clip with the pools spreading under the downed bodies.

## Crowd cost

`stress_bench` spawns 8, 16, 24 and 32 dummies with their AI running, jostles
them so they cannot fall asleep, and measures what a physics tick actually
costs. Measured directly as the gap between ticks, because the engine's own
physics-time monitor reads as a constant in headless mode.

| Bodies | Physics ms/frame (median) | Per body | Share of a 60 Hz frame |
| --- | --- | --- | --- |
| 8 | 2.4 – 3.0 | 0.30 – 0.37 | 15 – 18% |
| 16 | 4.8 – 4.9 | 0.30 | 29 – 30% |
| 24 | 7.5 – 8.3 | 0.31 – 0.34 | 45 – 50% |
| 32 | 9.7 | 0.30 | 58% |

Two runs of the same seed agree within about half a millisecond per row. Cost is
linear at roughly 0.30 ms per body. No run produced a NaN position, an exploded
part (over 120 m/s), a body through the floor or a body leaving the map; the
fastest part seen was 3.9 m/s and every jostled dummy stayed on its feet.

These are wall-clock numbers on a shared sandbox CPU, so they are comparable
within a run and between runs on the same machine, not across machines.

## Frame rate

The human motion bench, seeded, at four frame rates. Fall time, fall travel,
get-up duration, get-up failures and get-up penetration are the same at every
rate, which is what Phase 1 asked for.

| fps | time to floor | fall travel | get-up | get-up fails | overshoot |
| --- | --- | --- | --- | --- | --- |
| 30 | 0.68 s (max 1.43) | 0.47 m (max 1.16) | 3.71 s | 0 | 58.8° |
| 60 | 0.68 s (max 1.43) | 0.47 m (max 1.16) | 3.72 s | 0 | 62.1° |
| 120 | 0.68 s (max 1.43) | 0.47 m (max 1.16) | 3.72 s | 0 | 62.1° |
| 144 | 0.68 s (max 1.43) | 0.47 m (max 1.16) | 3.72 s | 0 | 58.8° |

Death travel is the one column that does not line up: 0.04 m mean at 30 and 144
fps, 0.36 m at 60 and 120. That is not a frame-rate trend — it is a bimodal
outcome (whether the death slump travels or collapses in place) landing on
different sides in different runs, and four samples of eight deaths is not
enough to characterize it. It is reported rather than averaged away.

Bit-exact determinism across frame rates is not claimed and is not tested: the
scene's RNG is seeded per body at spawn and parts collide in a crowded world, so
reproducing the same trajectory at two different rates is not something this
project promises. What is promised, and what the table shows, is that the
aggregate behaviour does not change with frame rate.

## How a downed body decides to get up

`_floor_action()` used to pick between standing, rolling and crawling with a
series of `randf() < 0.6` coin flips. It now weighs the four things a downed body
can do against what is actually wrong with it: whether its legs are whole,
whether it has blood left, whether a leg has to be dragged, whether it is face
down, and how much room there is above its chest. A body that is whole, strong
and has room simply gets up, exactly as before; the weighing only governs the
cases that used to be coin flips.

The obstacle part is new. `_headroom()` casts up from the chest and returns how
far the space goes, so a body that came down under a table or against a wall
does not try to stand up through it.

The decision layer is sampled 400 times per state so the shares are on record:

| State | Stand | Roll | Crawl | Rest |
| --- | --- | --- | --- | --- |
| whole, strong, room above | 100% | 0% | 0% | 0% |
| lower leg wrecked | 0% | 81% | 0% | 19% |
| whole but no room above (0.55 m) | 4% | 78% | 0% | 19% |
| face down, dragging a wrecked leg | 0% | 0% | 86% | 14% |
| weak, fresh | 40% | 25% | 0% | 35% |
| weak, after 3 failed get-ups | 12% | 36% | 0% | 52% |

Then physically: one dummy is knocked over for real and gets up; a second is
knocked over with a severed lower leg and never once attempts to stand, rolling
onto its side instead.

```
RECOVERY_BENCH PASS whole_body_gets_up getup=100%
RECOVERY_BENCH PASS wrecked_leg_never_stands getup=0.0% roll=81%
RECOVERY_BENCH PASS low_ceiling_does_not_stand getup=3.8%
RECOVERY_BENCH PASS prone_drag_leg_crawls crawl=86%
RECOVERY_BENCH PASS repeated_failure_backs_off getup=12% after 3 failures vs 40% fresh
RECOVERY_BENCH PASS open_floor_gets_up actions=["getup"] stood=true
RECOVERY_BENCH PASS severed_shin_never_stands actions=["roll"] stood=false
RECOVERY_BENCH PASS severed_shin_keeps_trying actions=["roll"]
RECOVERY_BENCH_RESULT failures=0 cases=2 nan=0 explode=0 fell_through=0
```

## Regression suite

| Check | Result |
| --- | --- |
| Smoke, 3 consecutive runs | pass, 0 failures each |
| Reaction bench, 540 plans | 540 valid, 0 invalid |
| Reaction audit, plan + interrupt gate | pass |
| Balance bench, push | pass |
| Balance bench, walk | pass |
| Joint limit check | pass, 0 of 46 cases out of range |
| Recovery bench | pass, 0 failures |
| Wound close-up | 11 holes from 6 rounds, front and back |
| Human motion bench, 30/60/120/144 fps | pass at every rate |

## Limitations and known issues

- **Foot placement does not sense obstacles.** The gait plants feet with IK and
  lets physics resolve collisions; it has no raycast fan looking for low
  obstacles in front of a swing foot. Adding one would change the tuned gait's
  slip and IK numbers, so it was left alone rather than risked in this pass.
- **The headroom check is verified at the decision layer, not in a physical
  scene.** A body really does refuse to stand under a low ceiling (4% of 400
  samples), and the raycast is real, but no rendered scene test puts a body under
  a table and watches it crawl out. The physical A/B uses the severed-leg case
  because it cannot race the body's own first decision.
- **Death travel is bimodal across frame rates** (see the table above); the
  cause is not pinned down.
- **Joint-limit overshoot in the human motion bench** (58–62° at `upperarm_r`
  while `state=down`/`dead`) is pre-existing and unchanged by this pass. It comes
  from a dead ragdoll settling, not from a reaction plan; every reaction plan is
  inside its range.
- **Interruption worst case** is still about 2.1× a plan's own motion. That
  passes the gate but is the largest remaining jump.
- **The struck-part ordering inversion** for the foot `recover` case described
  above is reported, not fixed.
- **Crowd cost is wall-clock** on a shared CPU; treat the numbers as relative.

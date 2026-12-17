# Human motion system (v3)

How a GRAYBOX dummy stands, reacts, falls, dies and gets back up. It replaces
the earlier `reaction_controller.gd` and `active_ragdoll.gd` prototypes.

The project runs on **Jolt Physics** (`project.godot`:
`3d/physics_engine="Jolt Physics"`, 12 velocity steps and 4 position steps).

## Pieces

| File | Role |
| --- | --- |
| `scripts/person.gd` | Owns the 15 rigid parts, health, wounds, dismemberment and the state machine `idle -> stagger -> down -> getup -> idle` / `dead`. Public API: `take_hit`, `parts`, `part_defs`, `part_detached`, `joints`, `ragdoll`, `dead`, `state`, `can_get_up`, the `died` signal and `play_reaction`. |
| `scripts/body_rig.gd` | Kinematic rig: poses as joint-local quaternions, forward kinematics, strict-hinge two-bone IK (`solve_limb`), pose blending and capture. Wrist and ankle orientations from IK are clamped to the real joint range. |
| `scripts/body_animator.gd` | Standing animation, built in layers: relaxed stance, breathing and sway, attention toward the shooter, flinch tracks (`dummy_reactions.gd`), impact springs on the struck chain, injury holds (the hand presses the wound, the body guards it, a limp), and leg IK. |
| `scripts/muscle_driver.gd` | Muscles for the physics phases. PD torques toward a target pose are applied equal and opposite to child and parent, so the muscles shape a fall but never push the body around. Uses realistic per-joint torque limits, a tone value (0 = dead, 1 = tense) and passive joint friction. Poses: `brace_pose` (arms reach toward the floor, chin tucks), `crumple_pose`, `rest_pose`. |
| `scripts/body_joints.gd` | Anatomical Jolt joints. Knees and elbows are hinges. Wrists and ankles are swing-twist cones. Everything else is a 6DOF joint with its twist along the bone. Also `clamp_rel` / `overshoot`: the nearest allowed rotation, which the bench and the IK use. |
| `scripts/locomotion.gd` | Standing balance and walking. The body is a linear inverted pendulum over the feet: the capture point says when the ankles are enough and where a recovery step has to land. Gait (walk / run) with heel-strike and toe-off, double support, limp, strength, and per-person cadence, arm swing, posture and stance width. Gives the animator foot targets and a whole-body layer (lean, pelvis turn, arm swing, balance-reflex arms). |
| `scripts/dummy_ai.gd` | A small brain for a standing person: idle / walk / flee. It only sets the locomotion's wish (velocity, heading, walk or run); steering is a fan of rays against the world plus separation from other people. |
| `scripts/getup_motion.gd` | Kinematic get-up from where the body lies. Prone: push-up, hands and knees, half kneel, stand. Supine: sit up on the hands, knees up, deep crouch, stand. Hands, knees and feet are planted with IK. Steps arc off the floor, palms turn flat as they reach the floor, and no part is allowed below the floor. |

## Behaviour

- **One leg bullet staggers.** Two leg hits within 2.5 s (or 50 damage) buckle
  that knee. Pelvis hits knock down at 45 damage and torso hits at 66
  accumulated damage.
- **Knockdown.** The body becomes a live ragdoll with braced muscles. After at
  least 2.2 s on the floor and 0.45 s at rest (forced after 6 s) it gets up
  where it lies, facing the way the body points.
- **Death.** Muscle tone drains and the body crumples under gravity. A
  headshot drops the body in place and it slumps to a random side (there is
  no movie-style launch). A fatal body hit drives the chest back and the
  body folds.
- **Shot while getting up / kneeling / crawling** the body goes physical from
  the pose it is in, with that pose's motion, and falls again.
- **Floor behaviour.** A hurt body on the floor curls toward its worst wound
  (only once it is really lying down; a curl while kneeling would hold it
  up). Every 1.8–3.6 s it does something: gets up, tries and fails (weak
  from blood loss), rolls onto its side or front (a speed-controlled turn
  about the spine, far knee and arm leading), or crawls on its elbows,
  dragging a shot leg.
- **Knee catch.** A leg that gives way can be caught on that knee
  (`traits.kneel` chance): the knee goes to the floor, the other foot stays
  planted, and after a moment the person pushes up and stands.
- **Blood.** Each wound bleeds at a rate by body part and damage, decaying as
  it clots (tau 25 s limbs, 40 s trunk); stumps bleed hard. Below 80% blood
  the person is weaker and sways, below 60% drops to a knee, below 47%
  collapses, at 30% dies (`died` is emitted). Drips leave a trail every
  0.3–0.55 m while moving; bodies on the floor pool.
- **Hit push.** A standing hit pushes the balance model along the bullet
  (more for the trunk than a hand), turns the body by the lever arm of the
  hit, and dips the knee of a shot leg. Shotgun pellets carry 0.6 of a
  rifle round's push.
- **Balance recovery.** Small pushes are taken with the ankles; bigger ones
  with steps toward the capture point. A sideways shove gets a wide
  side-step, and a cross-over step in front of the stance leg when a
  side-step can't reach. Six steps without catching it, or a step far
  beyond reach at speed, means a fall. The arms react to the direction:
  forward when falling back, bracing when falling forward, sideways the low
  arm reaches out and the high arm goes up.
- **Running trip.** A leg knockdown while running pitches the upper body
  forward over the leg with the run's momentum.
- **Blasts.** `blast(center, radius, power)`: falloff (1 − d/r)^1.5. The
  nearest parts take the damage (wounds, bleeding, possible dismemberment);
  inside the strong zone the body goes physical and is thrown, at the edge
  it only staggers.
- **Variety.** `configure(seed, height, build, personality)` before the
  person enters the tree: height 0.92–1.08 and build 0.88–1.15 scale the
  part sizes, joints and masses (mass ∝ height × build²); the get-up keys
  and gait scale with the height. Personalities (normal, tough, panicky)
  set the push, knock-down threshold, kneel chance, flee, bleed, get-up
  speed and pain multipliers.
- **Severed limbs** fall away. Hitting them no longer staggers the owner.
- **Colliders.** The head, hands and feet use rounded capsule colliders. Box
  edges made the floor contact flip between corners, which popped the
  ankle and neck joints for a frame.

## Tests

```bash
godot --headless --path . --fixed-fps 60 -- --smoke                           # gameplay smoke test
godot --headless --path . --fixed-fps 60 res://tools/balance_bench.tscn -- 1 push   # pushes of growing size
godot --headless --path . --fixed-fps 60 res://tools/balance_bench.tscn -- 1 walk   # walk / run / turn / stop
godot --headless --path . --fixed-fps 60 res://tools/human_motion_bench.tscn -- 1234   # motion bench (seed)
godot --headless --path . --fixed-fps 60 res://tools/joint_limit_check.tscn   # joint ranges hold
godot --headless --path . -s res://tools/reaction_bench.gd                    # 540 reaction plans
godot --headless --path . --fixed-fps 60 -- --diag                            # ragdoll diagnostics
```

`human_motion_bench` runs 8 dummies through four rounds:

1. A leg knockdown and get-up.
2. A torso burst and get-up.
3. A knockdown on the other leg and get-up.
4. A kill.

It fails (exit code 1) on any of these:

- A NaN position.
- A joint stretched more than 15 cm, or more than 3 frames with a joint stretched more than 5 cm.
- More than 0.2% of ragdoll joint-frames over 25° past their range, or any single frame over 90° past.
- A fall that takes longer than 2.5 s.
- Fall travel over 1.6 m.
- A get-up that fails or sinks more than 6 cm into the floor.

The 25° figure is a noise margin. The bench's swing/twist split differs from
Jolt's internal one by up to about 20° at extreme swings
(`joint_limit_check` confirms the limits themselves hold).

Results on 10 seeds (1234, 7, 99, 5, 42, 2026, 31337, 8, 11, 77):

- All 10 pass, and runs are reproducible (the same seed gives the same numbers).
- 0 NaN.
- 24 of 24 get-ups per seed, each about 3.7 s, mixed prone and supine.
- Joint stretch is at most about 5 cm (worst seed 0.050 m), with no frame over 5 cm.
- Mean time to the floor is about 0.65 s (worst case 1.6 s).
- About 0.5 ms of physics per dummy.

`tools/motion_lab.tscn -- <scenario> <yaw> <frames>` records a scenario for
visual review (use `--write-movie`). Scenarios include leg_one, leg_two,
leg_back, back_shot, torso_burst, torso_kill, head_kill, head_graze, side_shot,
pelvis, arm_light, arm_heavy and knock_twice.

## Quality gates (each scenario)

1. **Trigger accuracy.** The hit part, the incoming direction, the force and the current stance all shape the response.
2. **Initial response.** The impacted part moves first and neighbouring joints follow slightly later. There is no instant full-body rotation.
3. **Whole-body compensation.** The pelvis and torso shift. A planted foot stays planted unless a step is needed.
4. **Anatomy.** Elbows and knees bend only the right way. Wrists, neck and shoulders stay within their ranges.
5. **Continuity.** Pose and velocity carry smoothly from one action into the next. Repeated hits interrupt or combine gracefully.
6. **Physics.** Motion comes from forces and torques, not transform teleports. There is no jitter, joint explosion, floor penetration or spontaneous spinning.
7. **Context.** Dead, detached, airborne and downed bodies don't play standing or guarding reactions.
8. **Variation.** Timing and amplitude vary a little, within bounds, and a fixed seed makes test runs reproducible.
9. **Performance.** Many dummies at once must stay responsive.
10. **Visual approval.** Watch recordings from several angles before calling a scenario done.

## Known limits

- The 528 procedural reaction plans in `dummy_reactions.gd` are formula-driven,
  not individually reviewed.
- Hard impacts can push a joint past its range for a few frames. Jolt
  resolves joints iteratively, so this is soft-constraint behaviour.
- The get-up, kneel and crawl are kinematic keyframed motions (with IK
  contacts), not physically simulated; a hit during them hands the body back
  to physics.
- A sideways shove of about 1.2 m/s or more usually ends in a fall after
  a few steps (forward / back pushes of that size are caught).

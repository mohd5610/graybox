# Injury response decision layer: integration contract

The new `scripts/injury_behavior.gd` is a **standalone, testable behavior state machine**, not a completed visual animation or an autonomous NPC. It provides decisions for stagger, protect, flee, brace, down, recover, and dead states. The benchmark validates transitions only.

## Required integration before gameplay

1. Create one `InjuryBehavior` instance per dummy in `person.gd` and call `on_hit(part, damage, source_position)` for nonfatal hits. Do not overwrite the existing reaction controller.
2. Each physics tick, feed grounded status, balance confidence, threat visibility, and locomotion availability into `step()`.
3. Feed `hold_injured_arm`, `support_hand`, and `wound_part` into an **actual two-bone reach/IK solver** with elbow limits, collision avoidance, and contact-distance measurement. The current static HOLD_POSES alone cannot guarantee the opposite hand touches the wound.
4. Feed `run_away` and `threat_world` into the NPC navigation/active-ragdoll locomotion system, with obstacle avoidance and safe pathfinding. `gait_scale` reduces pace for leg injuries.
5. Give falling, death, and detachment authority over this behavior. Do not force a standing pose while downed or dead.
6. Visual-test standing and running with a left/right arm injury, repeated hits, bracing, and getting up. Check opposite-hand-to-wound distance, elbow hyperextension, balance, angular speed, and FPS. Keep the existing fall baseline as a regression test.

## Test

`godot --headless --path . -s res://tools/injury_behavior_bench.gd`

**Status:** The decision layer is implemented; runtime Godot tests and gameplay wiring are not completed here. The branch is intentionally separate from the concurrent animation implementation.

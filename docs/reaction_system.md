# Mohdk Sandbox: procedural dummy reactions (experimental)

This branch adds **540 addressable reaction scenarios** (15 body parts x 4 intensity levels x 3 impact directions x 3 response styles). These are **generated reaction plans**, not 540 hand-keyframed animations. The planner is standalone so the existing ragdoll/fall physics remains unchanged until explicitly integrated.

## Integration

1. Add `res://scripts/dummy_reactions.gd` as a child script/node on the dummy or instantiate it as a child of `person.gd`.
2. Connect `reaction_requested(plan)` to the active-ragdoll muscle/pose controller. Interpret `pose_targets` as local relative joint rotations in radians; clamp to joint limits and blend using `blend_weight()`.
3. From the hit pipeline call `react(part_name, damage, to_local(hit_world_position), "flinch")` for initial impact. Use `"guard"` for a protective follow-up and `"recover"` for returning to idle. For holding a hurt arm, read `hold_injured_limb` and schedule a guarded pose until the damage state clears.
4. Keep impulses, detachments, knockdowns, and the dead state in the existing physics controller. Never apply pose targets to detached parts or dead ragdolls.
5. Run `godot --headless --path . -s res://tools/reaction_bench.gd` to validate the scenario catalog. This validates data only, not visual realism or Godot physics stability.

## Next engineering tasks

- Wire planner into current `person.gd` after the in-progress active ragdoll branch is merged; avoid changing the file concurrently.
- Build PD muscle target tracking with per-joint angular limits, max torque, and fade-out on death.
- Add persistent injury states, guarding opposite arm, bracing contacts, and natural recovery sequences.
- Benchmark overshoot, joint-angle violations, angular velocity, settling, and multi-dummy frame time; compare against the known-good falling baseline.

**Status:** untested in a Godot runtime here. Do not describe the catalog as 540 finished animations or merge without running the bench and visual tests.

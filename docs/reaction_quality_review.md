# Mohdk Sandbox: human-quality reaction review

## Current state and limitations
The existing `dummy_reactions.gd` emits 540 parameter combinations, **not** 540 hand-reviewed animations. The current pose-target generator uses broad shared formulas, has no pose solver, no joint-limit validation, no actual foot placement, no persistent injury state, and no runtime visual review. Do not call this production-ready. Preserve the existing falling controller while iterating.

## Human motion quality gates (each scenario)
1. **Trigger accuracy**: affected body part, incoming direction, force and current stance all influence the response.
2. **Initial response**: impacted part moves first; neighboring joints follow with a slight offset. No instantaneous full-body rotation.
3. **Whole-body compensation**: pelvis and torso shift realistically; planted foot stays planted unless a recovery step is needed.
4. **Anatomy**: elbows and knees respect their allowed bending direction; wrists, neck and shoulders remain within calibrated limits.
5. **Continuity**: pose and angular velocity transition smoothly from previous action to reaction and back. Repeated impacts interrupt or combine reactions gracefully.
6. **Physics**: forces and torques, not transform teleports; no jitter, joint explosion, floor penetration, or spontaneous spinning.
7. **Context**: dead, detached, airborne and downed bodies do not play incompatible standing or guarding reactions.
8. **Variation**: small bounded timing and amplitude differences, with a reproducible random seed for tests.
9. **Performance**: multiple simultaneous dummies must remain responsive.
10. **Visual approval**: inspect recordings from front, side and rear in slow motion and at normal speed. A generated scenario only becomes an approved animation after visual review.

## First hand-review batch (12 distinct cases)
| ID | Human movement intent | Key check |
| --- | --- | --- |
| upperarm_l:light:front:flinch | Left upper arm recoils; shoulder lifts subtly, torso counters | No shoulder dislocation |
| upperarm_r:heavy:side:guard | Right arm recoils; left arm moves protectively toward right arm | No hand clipping through torso |
| forearm_l:medium:front:guard | Left forearm retracts; right hand approaches left forearm | No elbow hyperextension |
| hand_r:light:side:recover | Right wrist withdraws, hand relaxes, posture settles | No robotic snap |
| torso:medium:front:flinch | Chest recoils, shoulders follow, weight shifts back | Feet remain stable |
| torso:heavy:back:flinch | Torso pitches forward with delayed head response | No neck whip |
| pelvis:medium:side:recover | Hip shifts and stance compensates | Pelvis stays supported |
| head:light:front:flinch | Head pulls back with modest neck motion | Neck limit respected |
| thigh_l:medium:front:flinch | Left leg recoils and right leg accepts weight | Right foot plants |
| shin_r:heavy:side:guard | Right knee buckles and protective step is attempted | No knee inversion |
| foot_l:light:front:recover | Left foot withdraws and replants | No foot skating |
| head:critical:back:guard | Transition to ragdoll takes priority over guarding | No impossible conscious pose |

## Acceptance before scaling to 540
- Implement a proper joint-target-to-torque adapter compatible with the current ragdoll controller.
- Add separate impact, protective follow-through, and recovery stages, each with independently tuned timing.
- Fix side-direction ambiguity: left-side and right-side incoming impacts need distinct signed directions.
- Separate injured-arm *holding* from momentary guard; holding requires sustained state and opposite-hand positioning.
- Add grounded/airborne/dead/detached checks and an interruption policy.
- Add visual replay capture and per-case pass/fail notes. Review the first 12 cases individually, tune them, then expand in batches.

**Review status: specification only. No animation has been visually approved or run in Godot by this document.**

# GRAYBOX -> Unreal Engine 5.9 C++ port

Port of the Godot GRAYBOX sandbox into this project as a native C++ module (`Source/Graybox`).

## Run
- Editor: open `graybox.uproject` (map `/Game/GB_Arena`, GameMode `GrayboxGameMode`).
- Standalone: `UnrealEditor graybox.uproject -game`
- Smoke test: `UnrealEditor graybox.uproject -game -GBTest` (logs `GBTEST ...` lines to `Saved/Logs/graybox.log`).

## Ported (C++)
- **Arena** (`GBArena`): tiled gray floor, dark walls + caps, concrete blocks, red containers, centre cover,
  corner pillars, helipad with H, raised deck + ramp + parapets. Same layout constants as `scripts/war/graybox_map.gd`.
- **Player** (`GBCharacter`): first-person controller (WASD 5.2 m/s, SHIFT sprint 8 m/s, SPACE jump, mouse look),
  fly mode (V, wheel speed, SPACE/CTRL up-down), ADS (RMB, FOV 82 -> 58),
  weapons: AKM (30 rounds, auto 0.105 s, 30 dmg, reload 1.5 s), pump shotgun (9 pellets x 14 dmg, 6 shells, 0.82 s pump, reload 2.4 s),
  frag grenade (throw 13 m/s + up, 2.5 s fuse, 6 m blast, 1.1 s cooldown), recoil, spread, muzzle flash/light, viewmodels.
- **People** (`GBPerson`): 15-part jointed mannequin matching `assets/rthro/model.json` proportions,
  per-part HP, head x2.2 / torso x1.15 / pelvis x1.05 damage, physics constraints, knock-down ragdoll with get-up,
  dismemberment (limb + attached descendants), headshot decapitation + neck spray, blast damage/impulse,
  blood spray drops, growing blood pools, wall holes, gibs, wound marks, AI wander + flee on gunfire.
- **Gore** (`GBGore`): pooled blood drops/splats/pools/gibs, explosion flash + dust + scorch, cleanup.
- **HUD** (`GBHUD`): crosshair, hit/kill markers, weapon + ammo panel, reload bar, kill feed, people/gore counters,
  controls hint, fly badge, paused overlay.
- **Controls**: G spawn, X clear, C cleanup, T toggle AI, B cycle gore low/normal/extreme, V fly, 1/2/3 weapons, R reload, ESC release mouse (click to recapture).

## Not yet ported
- Main menu / mode select screens (game launches straight into the sandbox).
- War mode (third-person tactical battle sim, squads, orders, cover AI, deployment UI).
- Custom Rthro part meshes + layered procedural animator/IK/muscle/get-up motion (uses box mannequin + simplified pose/ragdoll).
- Synthesized audio (shots, impacts, grunts, ambience).
- Full DummyAI perception/cover/reaction system (simplified to wander/flee/flinch).

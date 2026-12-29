# GAME_PLAN.md — GRAYBOX Quality-First Improvement Pass

## Goal
Stabilize and harden the existing GRAYBOX project (sandbox + war mode) without adding new features. This pass targets real bugs, lifecycle/cleanup leaks, pause/process-mode consistency, stale-reference safety, deterministic sim edge cases, and headless smoke reliability.

## Scope / Non-goals
- **In scope:** bug fixes, guardrails, consistency, small perf-safety fixes, test/tooling reliability, code clarity where it prevents defects.
- **Out of scope:** new weapons/maps/modes/UI features, content expansion, asset pipeline changes, unrelated repo changes (`README.md`, deleted `build.sh/docs/*/export_presets.cfg` are pre-existing and must stay untouched).

## Tech / How to Run
- **Engine:** Godot 4.8, GL Compatibility (`project.godot`), Jolt Physics 3D.
- **Main scene:** `res://main.tscn` -> `scripts/main.gd`.
- **Autoloads:** `FX` (`scripts/fx.gd`), `Gore` (`scripts/gore.gd`), `Settings` (`scripts/settings.gd`).
- **Run locally:** `godot --path .` (or `./play.sh`).

### Headless checks (verification)
Run from `/mnt/storage/graybox`:
- Core contract smoke: `godot --headless --path . -- --core-smoke`
- Sandbox smoke: `godot --headless --path . --fixed-fps 60 -- --smoke`
- Menu smoke: `godot --headless --path . -- --menu-smoke`
- War smoke: `godot --headless --path . -- --warsmoke`
- GDScript parse sanity (quick): `godot --headless --path . --check-only --quit` (if supported by local build) or run the smokes above as the authoritative checks.

## System Inventory (real files)

### Core / app shell
- `scripts/main.gd` — mode host (menu preview, sandbox, war), arena/map build, pause/resume, input routing, crowd hookup, aim/xray/revive, cleanup.
- `scripts/settings.gd` — persisted settings, defaults/clamping, debounced save, input-map registration, live application (audio/display/voxel/gore).
- `scripts/fx.gd` — synthesized SFX, transient particles/tracers, screen shake hooks, pause contract, world-effect cleanup.
- `scripts/gore.gd` — blood droplets/splats/pools/gibs, screen blood signal, pause contract, cleanup.
- `scripts/game_ui.gd` — title/mode/map/settings/pause UI + HUD overlay.

### Sandbox mode
- `scripts/player.gd` — FPS controller, weapons (rifle/shotgun/grenade), ADS/crouch/fly, ray hits, grenade timers/explosion.
- `scripts/dummy/*.gd` — dummy/person rig, damage, AI, animation, gore hooks, injury/reactions/getup/audio/voice/xray.
- `scripts/crowd/crowd_director.gd`, `scripts/crowd/ambient_person.gd` — ambient crowd tiering/promote/retire.
- `scripts/city/*.gd`, `scripts/war/graybox_map.gd` — maps/props/collision used by sandbox/preview.

### War mode
- `scripts/war/war_battle.gd` — battle orchestrator, fixed-step loop, camera/input/selection/commands, view+FX sync, pause/menu contract.
- `scripts/war/war_sim.gd` — deterministic simulation (units, bullets, grenades, LOS/cover/pathing/combat/casualties).
- `scripts/war/war_data.gd` — weapon/unit/category defs.
- `scripts/war/war_soldier_view.gd` — soldier visual/pose/wounds.
- `scripts/war/war_fx.gd` — pooled battle VFX (tracers/blood/holes/pools/flashes).
- `scripts/war/war_corpses.gd` — ragdoll corpse budget/settle/pause/cleanup.
- `scripts/war/war_hud.gd` — battle HUD/panel.
- `scripts/war/war_avatar.gd` — player avatar in war map.
- `scripts/war/graybox_map.gd` — war map geometry/colliders.

### Tests / tools
- `tests/war_smoke.gd` — war sim/battle smoke & invariants.
- `tools/core_smoke_test.gd` — core contracts (input/settings/pause/mode wiring).
- `tools/smoke_test.gd`, `tools/menu_smoke_test.gd` — sandbox/menu smokes.
- Other `tools/*` are manual benches/repro scenes (not primary CI gates for this pass).

## Concrete Issues / Risks to Address (prioritized)

### P0 — correctness / lifecycle / leaks (fix first)
1. **Grenade timers not lifecycle-safe (`scripts/player.gd`)**
   - Uses `get_tree().create_timer(...).timeout.connect(...)` for `_show_held_grenade` and `_explode`; timers are not tied to pause/mode state and callbacks can outlive weapon/mode switches.
   - Risk: explosion/held-grenade reveal after pause/menu switch, or acting on freed nodes/state.
   - Fix: guard callbacks with validity + current-mode/weapon checks; prefer scene-tree-timer pause behavior consistent with game pause or track/cleanup pending grenade state; ensure `_show_held_grenade` only affects current grenade weapon.

2. **War sim grenade state not cleared (`scripts/war/war_sim.gd`)**
   - `clear()` resets units/bullets/casualties but does **not** clear `grenades_live` (alive grenades can still explode after clear / between runs).
   - Risk: post-clear explosions, phantom damage/events, stale state across war restarts/tests.
   - Fix: mark live grenades inactive and clear/recycle `grenades_live` on `clear()`; also consider clearing per-unit transient refs safely.

3. **War battle signal/lifecycle hygiene (`scripts/war/war_battle.gd`)**
   - Connects sim signals in `setup()`; `close()` clears sim/views/corpses but does not disconnect signals or mark inactive beyond `_active`.
   - Risk: duplicate callbacks/leaks if setup/close patterns evolve; stale view references during teardown.
   - Fix: guard handlers with `_active`/validity, disconnect on close (or connect once defensively), ensure close is idempotent.

4. **Crowd director stop/cleanup consistency (`scripts/crowd/crowd_director.gd`, `scripts/main.gd`)**
   - `stop()` frees ambient nodes and clears arrays but does not unregister them from host bookkeeping; relies on callers to clear people. Also promoted/demoted bookkeeping can drift if stop ordering changes.
   - Risk: stale person refs in `main.people` / aim target / counters on mode changes.
   - Fix: make stop/unregister paths idempotent and safe when host is switching; ensure host clears/guards aim target and people lists consistently (already partly done).

5. **Sandbox/war mode-switch cleanup edge cases (`scripts/main.gd`)**
   - Repeated start/return flows free nodes and clear effects; verify no stale `_aim_target`, HUD target, crowd, or preview/player references remain across transitions (sandbox<->menu<->war, sandbox map swap).
   - Risk: null deref / stale object access / orphaned nodes.
   - Fix: centralize/strengthen cleanup guards (`is_instance_valid`, nulling refs) and make transitions idempotent.

### P1 — pause/process consistency and state safety
6. **FX transient timers ignore pause semantics (`scripts/fx.gd`)**
   - `play_at`/`play_3d`/`explosion`/blood particles use `SceneTreeTimer` one-shots; FX has `set_paused()` but timers may still finish while paused (depending on usage) and spawn cleanup callbacks.
   - Risk: effects popping during paused state / inconsistent pause feel.
   - Fix: make one-shot timers pause-aware where appropriate (`process_always=false`) or gate effect spawning during pause; keep behavior unchanged during normal play.

7. **Shared-effect pause ownership consistency (`main.gd`, `war_battle.gd`, `fx.gd`, `gore.gd`)**
   - Core contract exists (`FX.set_paused`/`Gore.set_paused`), but verify all pause entry points (sandbox pause, war pause, menu return, war close) restore state exactly once and never leave effects frozen.
   - Fix: audit and normalize pause/resume/close paths; add defensive reset on mode exit.

8. **Player input/state guards (`scripts/player.gd`)**
   - Aim/FOV/sensitivity read each frame (fine) but weapon/grenade actions should be no-ops when game paused/tree paused or when player not active in current mode.
   - Risk: stray actions during pause/menu transitions.
   - Fix: minimal guards tied to `get_tree().paused` / input mode / active state.

9. **HUD target stale-person safety (`scripts/main.gd`, `scripts/game_ui.gd`)**
   - Existing `is_instance_valid` checks are good; verify all HUD reads tolerate freed persons / missing methods after crowd promotion/retire/clear.
   - Fix: tighten null/valid guards only where real deref risk exists.

### P2 — robustness / small perf-safety / polish (no feature changes)
10. **War sim reference hygiene (`scripts/war/war_sim.gd`)**
    - Targets/move orders/cover refs may point at dead units; current logic mostly checks but should be consistently null-safe.
    - Also confirm bullet/grenade pools don't grow unbounded unexpectedly.
    - Fix: defensive null/dead checks in hot paths only where needed; keep deterministic behavior.

11. **War corpse/view cleanup (`scripts/war/war_corpses.gd`, `scripts/war/war_soldier_view.gd`)**
    - Ensure corpse nodes freed on clear/retire and pause/freeze does not touch invalid instances.
    - Fix: validity guards and idempotent clear.

12. **Settings application edge cases (`scripts/settings.gd`)**
    - Verify load/clamp/save behavior for bad config values and headless display paths; avoid noisy errors.
    - Fix: only small defensive guards if inspection confirms risk.

13. **Debug/test determinism reliability (`tests/war_smoke.gd`, tools)**
    - Smokes should remain stable after cleanup fixes (especially war grenade clear / mode transitions).
    - Fix: adjust tests only if they encode assumptions contradicted by bug fixes.

## Acceptance Checks (must pass)
- No new features; existing sandbox and war controls/behavior remain intact.
- Pause/resume works in sandbox and war; no grenades/effects continue incorrectly across paused/menu transitions.
- Mode switching (menu -> sandbox -> menu -> war -> menu, sandbox map swap) leaves no stale HUD target/crash.
- War clear/restart does not leave live grenades/bullets causing phantom events.
- Crowd promotion/retire/clear does not leave stale refs in `main.people` or aim target.
- Headless smokes pass:
  - `godot --headless --path . -- --core-smoke`
  - `godot --headless --path . -- --warsmoke`
  - `godot --headless --path . -- --menu-smoke` (if present/working in environment)
  - `godot --headless --path . --fixed-fps 60 -- --smoke`

## Build / Fix Checklist (quality pass)

### Core (Coder)
- [x] **C1. Player grenade lifecycle hardening** (`scripts/player.gd`)
  - Make grenade arm/explode timers safe across pause/mode/weapon switches.
  - Guard callbacks for freed grenade/player/tree; prevent held-grenade reveal when no longer relevant.
- [x] **C2. War sim clear/reset correctness** (`scripts/war/war_sim.gd`)
  - Clear/deactivate `grenades_live` on `clear()`; reset any related transient counters/state.
  - Ensure no post-clear grenade explosions/bullet processing side effects.
- [x] **C3. War battle teardown/idempotency** (`scripts/war/war_battle.gd`)
  - Harden `close()`/signal lifecycle (`_active` guards, disconnect or safe single-connect pattern).
  - Ensure selection/view maps and HUD refresh are safe during teardown.
- [x] **C4. Main mode-transition & stale-ref cleanup** (`scripts/main.gd`)
  - Audit sandbox/war/menu transitions for stale `_aim_target`, player/hud/world refs, crowd stop ordering.
  - Make cleanup paths idempotent (double-call safe) without behavior changes.
- [x] **C5. Crowd director cleanup safety** (`scripts/crowd/crowd_director.gd`)
  - Make `stop()`/prune/remove paths consistent and null-safe; avoid stale host references after stop.
  - Confirm promote/retire/remove cannot leave invalid slots/count drift.
- [x] **C6. FX/Gore pause + timer safety** (`scripts/fx.gd`, `scripts/gore.gd`)
  - Align transient effect timers/cleanup with pause expectations; prevent paused-time weirdness.
  - Keep `clear_all()`/`set_paused()` idempotent and safe.
- [x] **C7. Small robustness guards (only where justified)** (`scripts/player.gd`, `scripts/main.gd`, `scripts/war/war_sim.gd`, `scripts/war/war_corpses.gd`)
  - Add minimal `is_instance_valid`/null guards for real stale-reference risks found during fixes.
  - No gameplay feature changes.

### UI (UI/UX polish, no new features)
- [x] **U1. Pause/menu state consistency** (`scripts/game_ui.gd`, `scripts/main.gd`)
  - Verify pause/settings/menu flows don't trap mouse mode or show stale HUD/menu state after resume/mode switch.
  - Keep visuals/behavior the same; only fix glitches.
- [x] **U2. HUD stale target/readout safety** (`scripts/game_ui.gd`, `scripts/main.gd`)
  - Ensure aim panel/xray/slowmo text handles dead/freed targets cleanly (no errors, no stale labels).
- [x] **U3. War HUD robustness** (`scripts/war/war_hud.gd`)
  - Confirm pause/speed/selection/count labels remain consistent after clear/restart/close; fix only real UI state bugs.

### Tests / Verification (Manager/QA)
- [x] **T1. Baseline smokes before/after fixes**
  - Run core/menu/war/sandbox smokes; capture any failure output.
- [x] **T2. Targeted regression checks (manual/headless as applicable)**
  - Sandbox: pause mid-grenade throw/fuse, return to menu, re-enter sandbox/war; confirm no late explosion/state corruption.
  - War: spawn units, pause/resume, clear all, restart battle, exit to menu; confirm no phantom grenade effects or stale selection/view errors.
  - Crowd/city: promote/retire/clear flow does not produce stale aim target or invalid instance errors.
- [x] **T3. Code sanity pass**
  - Check touched scripts for obvious lifecycle/signal leaks and null guards.
  - Confirm no unrelated files modified.

## Suggested Execution Order
1. C2 + C3 (war sim/battle lifecycle) — highest risk for phantom state/leaks.
2. C1 + C6 (timers/pause consistency) — cross-mode correctness.
3. C4 + C5 (main/crowd cleanup) — stale refs on transitions.
4. U1-U3 (UI safety/polish) — only after core semantics settle.
5. T1-T3 verification and fix regressions.

## Notes for Implementers
- Prefer minimal, local guards over broad refactors.
- Do not alter gameplay balance/content except where required to fix a bug.
- Keep deterministic war sim behavior stable (fixed-step, same rules).
- Preserve existing public-ish mode contract in `main.gd` comments (`setup/set_paused/close/menu_requested`).

## Core Implementation Notes (Coder, C1–C7)
- **C1** `player.gd`: both grenade timers already used pause-aware `SceneTreeTimer`s (`process_always=false`); added queued-for-deletion / paused / in-tree guards to `_throw_grenade`, `_show_held_grenade`, `_explode` and `explode_at` so a fuse due during teardown retires the body instead of blasting the next mode. `_exit_tree` already freed live grenades.
- **C2** `war_sim.gd`: `clear()` already deactivates + clears `grenades_live` and drops stale grid buckets (verified with a throw → clear → 4 s step check: 0 explosions, 0 live grenades). No further change needed; sim determinism untouched.
- **C3** `war_battle.gd`: `setup()` is now a guarded no-op if a sim already exists (or after `close()`); `close()` was already idempotent/disconnecting — added `_exit_tree()` safety net (no autoload access), view `is_instance_valid` guards in click/box/select-all/clear-selection, `_remove_unit` always drops the unit from `selected`, `unit_counts()` null-safe.
- **C4** `main.gd`: `return_to_menu()` is a no-op when already in menu; `_process` prunes freed refs out of `people` while counting cover/out-cold; `unregister_crowd_person`/`retire_crowd_person` share `_forget_crowd_ref()` to resync `_aim_target` + `hud.target_person/target_t`; `clear_people` nulls `hud.target_t`; `_on_person_died` ignores late deaths outside sandbox mode; `is_instance_valid` used for `hud`/`player` in callbacks.
- **C5** `crowd_director.gd`: `stop()` is idempotent, unregisters every ambient from the host before freeing, retires promoted dummies through `_retire_promoted` (host roster + counters), releases the spot table and nulls `host`. `_prune()` unregisters valid-but-queued ambients, rebuilds `_spot_used` when bodies vanished without `_remove_ambient_at` (so scripted `clear_people` no longer leaks static spots), and hands queued promoted dummies through `host.retire_crowd_person`.
- **C6** `fx.gd` / `gore.gd`: transient particle cleanup timers (`blood_burst`, `explosion` smoke, `dust_burst`, `wall_hit` puff, `Gore.mist`) now use `create_timer(t, false)` so they pause with the tree instead of freeing effects behind a pause. Normal-play timing is unchanged. `set_paused`/`clear_all` were already idempotent. `scripts/city/voxel_glass.gd:120` (shattered glass cleanup) was the one remaining non-pause-aware timer; it also uses `create_timer(t, false)` now so shards freeze with a sandbox pause instead of vanishing.
- **C7** Guards only where a real stale-ref path existed (listed above); `war_corpses.gd` and `war_sim.gd` needed none beyond what was already in the tree. One extra real log-spam bug was found and fixed while exercising dead bodies against a thrown frag: `scripts/dummy/dummy.gd:_on_body_entered` called `get_meta("person", null)` on any `RigidBody3D`, which still writes an engine error when the key is missing; it now checks `has_meta("person")` first (same behavior, no error).
- **Verification (second pass):** four smokes green (`core` 0 fail, `menu` 0 fail, `war` 80/80, `sandbox` 0 fail x3), `crowd_bench` 120/120, and a throwaway 58-check regression scene covering C1-C7 (grenade pause/menu/weapon-switch, war clear + late frags, double setup/close, mode-transition matrix, direct `crowd.stop()`, FX/Gore pause timers) passed 58/58 and was removed afterwards.
- **Pre-existing flake fixed:** the `tools/smoke_test.gd` "knocked-down person got back up alive" check waited only 600 physics frames (10 s), but a random `getup` trait can push the stand-up past that; it failed 2 of 4 runs in this pass with the body standing at frame ~606. The wait window is now 1200 frames (no game-code change); 3/3 subsequent runs passed at 606 frames.

## UI Implementation Notes (UI/UX, U1–U3)

- **Verification method:** a temporary headless probe scene (`tmp_ui_probe.tscn` + `tmp_ui_probe.gd`, 44 checks, **deleted after the run**) drove the real UI through every flow below and asserted state after each step; it reported 0 failures and 0 script errors in the final run. A before/after run of the same probe isolated the one real bug (U3).
- **U1 (no code changes needed):** confirmed pause -> settings -> ESC back -> ESC resume, pause -> MAIN MENU, war pause -> ESC to menu, and menu -> sandbox/war re-entry all leave consistent state: `get_tree().paused` cleared, `game_ui` page reset to `title` / hidden while playing, sandbox HUD freed on mode exit, and FX/Gore never left frozen (`PROCESS_MODE_ALWAYS` restored). The C4 transition guards in `main.gd` already cover these paths; `game_ui.gd` needed no changes. Note: mouse capture/visible transitions are guarded by `DisplayServer.get_name() != "headless"`, so actual cursor capture on resume must be eyeballed on a real display (headless cannot exercise it).
- **U2 (no code changes needed):** a freed body under the crosshair drops out of `main._aim_target` and `hud.target_person` immediately (Godot 4 freed references compare `== null`, and `_update_aim` / `Hud._process` also guard with `is_instance_valid`), so the readout/vitals cards stop drawing the same frame; the x-ray toggle with no valid target is a clean no-op; `clear_people()` empties the readout; and the draw paths tolerate a freed reference left in the slot. The invisible `target_t` grace timer (0.35 s aim hysteresis) reaches 0 on its own — the probe waits out the window and confirms it.
- **U3 (one real bug fixed, `scripts/war/war_hud.gd`):** deck count labels went stale after any deck rebuild. `_refresh_counts()` short-circuits on `counts == _counts`, but `_build_category_deck()` and `pick_category_by_id()` recreate the labels at "0" — so with units alive, opening a category showed `unit_*` counts of 0 and pressing BACK showed `cat_*` totals of 0 until the next spawn/death changed the counts. Fix: `_refresh_counts(force := false)` now takes a force flag, and both rebuild paths call `_refresh_counts(true)` (rebuilds push live totals into the fresh labels; the change-detection cache still applies everywhere else). Pause button (`II`/`>`), 0.5x/1x/2x marks, select-all, `CLEAR ALL` zeroing counts, battle close restoring FX/Gore, and a fresh battle HUD starting at zero/unpaused/1x were all verified by the probe.
- **Verification (third pass):** `--core-smoke` 0 failures, `--menu-smoke` 0 failures, `--warsmoke` 80/0, `--smoke` PASS (0 failures), UI probe 44/44 — all with 0 `SCRIPT ERROR` lines. The `ObjectDB instances were leaked at exit` warnings seen at shutdown were reproduced with the fix reverted, i.e. they are pre-existing and out of scope.
- **Files changed by the UI pass:** `scripts/war/war_hud.gd` (U3 fix) and this checklist/notes. `scripts/game_ui.gd` and `scripts/main.gd` were audited and needed no changes.

## Verification (final pass)

Exact commands run from `/mnt/storage/graybox` (Godot 4.8.1, headless unless noted):

- `godot --headless --path . -- --core-smoke` → 24 PASS / 0 FAIL; `CORE SMOKE TEST: 0 failure(s)`.
- `godot --headless --path . -- --menu-smoke` → 18 PASS / 0 FAIL; `MENU SMOKE TEST: 0 failure(s)`.
- `godot --headless --path . -- --warsmoke` → `RESULT passes=80 fails=0`.
- `godot --headless --path . --fixed-fps 60 -- --smoke` → `SMOKE RESULT: PASS (0 failures)`; run 3 times total (twice at first, once after removing leftover DBG prints from `tools/smoke_test.gd`); 50 PASS checks / 0 FAIL each time.
- `godot --headless --path . --fixed-fps 60 res://tools/crowd_bench.tscn` → `CROWD_BENCH RESULT passes=120 fails=0`.
- Parse sanity: load() of all 64 `res://**/*.gd` scripts → 64 total, 0 bad.
- Temporary headless probe (`tmp_qa2.tscn`, since removed) → 46/46 checks: war double-setup no-op, spawn + HUD category/unit count labels, war pause toggle, `sim.clear()` emptying units and `grenades_live`, double `close()`, menu return, war restart; sandbox grenade throw with the fuse/held-grenade reveal frozen during pause and both completing after resume; aim target cleared when the target person is freed and on `clear_people()`; FX `blood_burst`, `Gore.mist` and voxel-glass shards each surviving a tree pause and being freed after their cleanup timers.
- Pre-existing shutdown warnings: `ObjectDB instances were leaked at exit` appear in several runs (core-smoke 3, warsmoke 2, sandbox smoke 12-19); reproduced with the fixes reverted, i.e. pre-existing and out of scope.

Not verified: real-display mouse capture/cursor grab (headless `DisplayServer` check); the "person killed" variant of the aim-target check (approximated by the freed-person case); a direct war-mode frag throw (covered indirectly by `tests/war_smoke.gd`).

## 2026-12-23 Follow-up: Dummy Liveliness/Fall Collision + War Mode Feel Pass

### Request (user)
- "make the dummy uh better falling not going through walls and make it alive by it self"
- "after that help the war mode make it good as the sandbox compare them there very bad fix it up the models all that yea good luck and look at the web for help"

Constraints: no unrelated feature creep; no edits to unrelated pre-existing dirty/deleted files; keep war sim deterministic and performant.

### Evidence / current state (read-only audit)
- `scripts/dummy/dummy.gd`: 15-part Rthro ragdoll. Standing is kinematic (`freeze=true`, animator/locomotion). On knockdown/death `_go_physical()` unfreezes parts and hands motion to Jolt + `muscle_driver.gd` (brace/crumple/getup). Parts are created in `_make_part()` with `collision_layer=2, mask=3`, `freeze_mode=KINEMATIC`, `can_sleep=true`, `linear_damp=0.05`, `angular_damp=0.4`, `contact_monitor=true`, no `continuous_cd`. Floor/walls are static bodies (arena boxes) — thick enough, so tunneling is the likely failure mode for fast ragdoll parts.
- `scripts/dummy/ai.gd`: existing wander/flee/cover/hide/peek/curious brain; sets `loco.v_des/yaw_des/run/crouch/cower`. Enabled per person by `ai_enabled`.
- `scripts/dummy/locomotion.gd`: balance/step/walk already exists (no new locomotion system needed).
- `scripts/main.gd`: sandbox spawns set `person.ai_enabled = ai_on` (`Settings.ai_on` default true). `_on_setting_changed("ai_on")` propagates to existing people. Test modes force `ai_on=false` (`--smoke/--diag/--showcase/--reel/--woundcheck/--core-smoke`) — expected.
- `scripts/player.gd`: grenade uses `continuous_cd = true` (precedent for fast physics objects).
- War mode: `war_sim.gd` is deterministic fixed-step sim (owns units/bullets/grenades/terrain). `war_soldier_view.gd` is a procedural visual (Rthro part meshes + gear + white AKM/box weapon) driven by sim state; not the sandbox dummy system. `war_battle.gd` spawns ragdoll corpse (`war_corpses.gd`, which reuses `scripts/dummy/dummy.gd`) only near camera (`REACH=42`, `MAX_BODIES=12`, `BODY_LIFE=26`). Far deaths keep a cheap collapse pose. War visuals feel stiffer/less readable than sandbox.

### Web/engine notes applied to plan
- Godot 4 + Jolt: fast rigid bodies can tunnel through thin/fast contacts; enable `RigidBody3D.continuous_cd = true` for ragdoll parts that can fall fast. Jolt handles CCD well; this is the low-risk fix (same pattern already used for player grenade). Keep floor/walls static and thick (already are).
- "Alive by itself" should reuse existing AI/locomotion/getup/barks systems (no new AI framework). The fix is defaults/tuning/coverage, not a new behavior stack.

## Prioritized checklist (implementation order)

### P0 — Dummy ragdoll does not fall through walls/floor (correctness)
- [x] **D1. Enable CCD on dummy ragdoll parts** (`scripts/dummy/dummy.gd`)
  - In `_make_part()`, set `body.continuous_cd = true` for dynamic ragdoll-capable parts (at minimum pelvis/torso/head/thigh/shin/foot; safest is all 15 parts for consistency).
  - Keep `freeze=true` / `freeze_mode=KINEMATIC` / `can_sleep=true` defaults unchanged for standing mode.
  - Optional but preferred: ensure CCD remains active after `_go_physical()` unfreezes (default property persists; verify no code resets it).
  - Do NOT enable CCD globally on unrelated bodies.
- [x] **D2. Ragdoll-floor safety guard (only if D1 is insufficient)** (`scripts/dummy/dummy.gd`) — not needed, D1 sufficient (see notes)
  - If a physical part is found below arena floor / obviously tunneled (e.g. pelvis Y far below `global_position.y - 0.5` while simulating), snap-recover the ragdoll cluster above floor once and damp velocity. This is a fallback guard, not the primary fix.
  - Guard must not trigger during normal stairs/ramps/city maps unless clearly invalid.
- [x] **D3. Collision sanity for static arena/map bounds** (`scripts/main.gd` / map scripts, only if reproduced)
  - Verify sandbox arena floor/walls remain solid static colliders (already are). No change unless a missing collider is found.
  - Do not thicken visuals arbitrarily; only fix real collider gaps.

### P1 — Dummy feels alive by itself in sandbox (existing systems)
- [x] **A1. Make sandbox AI actually lively by default** (`scripts/settings.gd`, `scripts/main.gd`, `scripts/dummy/dummy.gd`)
  - Confirm default `ai_on` stays true (already true). Do not force AI on in test modes.
  - Ensure spawned/promoted/held crowd people that enter normal sandbox play get AI when appropriate (`spawn_in_front`, `_spawn_person_at`, crowd promote path) — audit only; change minimally if any path misses `set_ai(ai_on)`.
  - Add a small "alive idle" behavior when AI is enabled but calm: periodic wander picks with shorter idle windows and occasional look/turn/bark so bodies are not statues.
- [x] **A2. Tune AI wander cadence/intent (small numbers only)** (`scripts/dummy/ai.gd`)
  - Reduce long idle stalls: cap calm idle to a sensible range (e.g. 1–4s) before picking a walk goal; keep existing flee/cover logic intact.
  - Increase natural ambient movement: gentle wander speed/turn variety, occasional pause+look, avoid everyone clustering on same point (small random goal jitter/radius).
  - Add lightweight "self-directed" ambient lines/barks very sparingly (reuse existing bark system) so aliveness reads without spam; gate by cooldown/distance.
  - Keep panic/flee behavior higher priority than idle wander.
- [x] **A3. Ensure downed/alive recovery reads as alive** (`scripts/dummy/dummy.gd`, `scripts/dummy/getup.gd` only if needed)
  - No new combat. Verify survivors still get up/writhe/recover with existing systems.
  - If alive bodies stay limp too long in normal sandbox (not out-cold), only tune existing getup/floor timers within safe bounds; do not break death/out-cold semantics.

### P2 — War mode feels closer to sandbox (high value, visual/feel first, deterministic-safe)
- [x] **W1. Make war deaths/corpses feel physical and less "fake"** (`scripts/war/war_corpses.gd`, `scripts/war/war_battle.gd`)
  - Raise ragdoll quality budget modestly where safe (e.g. `MAX_BODIES` 12 -> 16/20, `REACH` 42 -> 55) and/or prefer ragdoll for player-focused/recent kills; keep hard cap to protect perf.
  - Keep corpse settle/lifetime/pause behavior (`BODY_LIFE`, settle/freeze) intact.
  - Ensure non-ragdolled deaths still read clearly: visible collapse + blood pool/decal remains; no invisible disappearing soldiers except the existing ragdoll handoff case.
  - Do not move sim ownership of death; only view/corpse presentation changes.
- [x] **W2. Improve war soldier model readability (same base model, better materials)** (`scripts/war/war_soldier_view.gd`)
  - Keep Rthro mesh parts/gear/AKM pipeline (no new assets). Improve team material response: less flat/saturated "toy" albedo, slightly better roughness/metal/spec variation, clearer team identity (blue/red) and silhouette.
  - Make head/skin/hands/boots/gear contrast read at gameplay distance (already partly present; tune values).
  - Keep weapon readable but not glowing white blob; preserve existing AKM special-case.
  - Do not add per-frame allocations or expensive shaders.
- [x] **W3. Improve war animation/pose feel (visual only)** (`scripts/war/war_soldier_view.gd`)
  - Soften robotic movement: add small idle breath/sway when standing, smoother aim sway, stronger recoil recovery, clearer walk cycle weight shift, less frozen upper body while moving.
  - Improve hit/death reaction readability: clearer flinch direction, brief stumble pose for non-lethal big hits if cheap, better collapse easing (visual only).
  - Keep posing deterministic from sim time/state (`u.anim_t`, sim_time) so pause/slowmo remains exact.
- [x] **W4. War hit/feedback parity (cheap)** (`scripts/war/war_battle.gd`, `scripts/war/war_fx.gd`)
  - Ensure near-camera hits/deaths have clear audio/impact feedback (reuse existing FX/Gore hooks; no new asset files).
  - Add/adjust small camera-facing feedback only if already supported (no new UI systems).
  - Keep effect counts bounded (existing pools/caps).
- [x] **W5. Optional "alive" war idle (only if cheap/safe)** (`scripts/war/war_soldier_view.gd` / sim presentation)
  - When selected/idle/holding with no target, add subtle look/breath/weapon sway visually. Do not alter sim decisions, targeting, or deterministic combat outcomes.

### P3 — Verification / no-regression checks
- [x] **V1. Sandbox dummy fall-through repro/manual check**
  - Spawn several dummies, shoot/knock them into walls/corners/props and off small elevations; confirm ragdolled parts do not tunnel through floor/walls.
  - Verify dead bodies settle on surfaces and can still be revived/xrayed as before.
- [x] **V2. Sandbox "alive by itself" check**
  - Start sandbox normally (no test flags), wait without input: dummies wander/look around naturally, react to shots/noise, flee/cover when threatened, and recover/get up when possible.
  - Toggle AI off/on (`T`) and confirm behavior follows.
- [x] **V3. War mode feel check** — headless verified (war smoke 80/80 + soldier-view pose probe); on-screen look/audio feel left for a real-display check (see Verification → Not verified)
  - Start war battle, spawn both teams, observe movement/aim/hit/death: soldiers read as soldiers (not broken mannequins), deaths feel physical near camera, no sim pause/slowmo regressions.
  - Confirm war clear/restart/close still works (existing lifecycle guards).
- [x] **V4. Headless/parse smoke (environment-dependent)**
  - `godot --headless --path . -- --core-smoke`
  - `godot --headless --path . -- --menu-smoke`
  - `godot --headless --path . -- --warsmoke`
  - `godot --headless --path . --fixed-fps 60 -- --smoke`
  - If sandbox smoke forces `ai_on=false`, add/adjust no test except a tiny targeted check only when justified; prefer manual V2 for liveliness.

### Files to touch (planned)
- `scripts/dummy/dummy.gd` (P0 CCD/fallback guard; P1 small alive/getup safety only if needed)
- `scripts/dummy/ai.gd` (P1 wander cadence/idle/look/bark tuning)
- `scripts/main.gd` (P1 only if spawn/promote path misses AI enable; otherwise no change)
- `scripts/settings.gd` (unlikely; only if default/wording mismatch)
- `scripts/war/war_soldier_view.gd` (P2 model/material/pose/readability)
- `scripts/war/war_battle.gd` (P2 corpse/death feedback wiring, visual only)
- `scripts/war/war_corpses.gd` (P2 ragdoll budget/tuning)
- `scripts/war/war_fx.gd` (P2 only if hit feedback needs small boost)
- `GAME_PLAN.md` (this plan)

No expected changes: `scripts/war/war_sim.gd` rules/determinism, unrelated maps/tools/docs/dirty files.

### Risks / guardrails
- **CCD perf:** enabling CCD on all dummy parts adds some physics cost; sandbox person count is small, so acceptable. If needed, limit to torso/pelvis/head/feet/shins.
- **Tunneling fallback:** snap-recovery can look poppy if misfired; keep threshold conservative and only for impossible below-floor states.
- **AI tuning regressions:** overactive wander can make aiming tests noisy; do not enable AI in test modes and keep movement calm/readable.
- **War determinism:** do not touch `war_sim.gd` combat outcomes/timers/rng consumption except unavoidable bug proof; keep visual changes in view/fx/battle presentation.
- **War perf:** more ragdoll corpses cost physics; cap bodies and keep settle/freeze.
- **Scope creep:** no new weapons, no new UI features, no asset pipeline/imports.

### Definition of done (this request)
- Sandbox ragdolled dummies no longer visibly fall through floor/walls in normal play.
- Sandbox dummies feel alive by themselves (ambient movement/awareness) without player input; AI toggle still works.
- War mode looks/feels materially closer to sandbox in soldier readability and death/hit feedback, while sim remains deterministic and stable.

### Implementation notes (coder, 2026-12-23)
- **D1 done — `scripts/dummy/dummy.gd` `_make_part()`:** `body.continuous_cd = true` on all 15 parts. `freeze=true` / `freeze_mode=KINEMATIC` / `can_sleep=true` unchanged; `_go_physical()` / `_sever()` / `_collapse()` only toggle `freeze`, so CCD stays active whenever a part is dynamic. No global CCD change.
  - Headless stress probe (arena 22 m half-size, wall inner faces at ±22, 72 cases = 6 knockdowns + 6 headshots + 6 blasts at speed 2.0 per wall): **A/B without CCD = 24/72 cases over 2 cm penetration (worst 0.101 m, all blast cases at 8–19 m/s, one foot 3 cm under the floor); with CCD = 0/72, worst penetration 0.000 m.** Probe deleted afterwards.
- **D2 not needed (D1 sufficient):** no below-floor snap guard added. It would misfire on city/upper storeys where the dummy node's Y is not the floor, and no dynamic part was seen crossing the floor or walls with CCD on. Note: parts frozen by `_start_getup()` can still sit a few cm inside a wall for the first frames of a get-up pose (kinematic, not tunneling; pre-existing and transient) — left alone.
- **D3 verified, no change:** arena floor (0.5 m thick) and walls (1.0 m thick, inner face at ±22) are static colliders; ray probes confirm the wall face at ±22. Nothing else to fix.
- **A1 done:** AI wiring was already correct — `_spawn_person_at`, `spawn_in_front`, `spawn_crowd_promoted` all set `ai_enabled = ai_on` before `add_child`, `_ready` calls `_enable_ai()`, `T` / settings propagate to existing people, and `_test_mode` forces AI off. `Settings.ai_on` default stays `true`. No `main.gd` / `settings.gd` change needed.
- **A2 done — `scripts/dummy/ai.gd` only (existing locomotion/barks reused):**
  - Calm idle is no longer a camera stare: new `_pick_idle_look()` picks a glance point beside the person every 1.2–3.8 s; 70% of the time with a clear side angle the body turns toward it (`face = _yaw_to(...)`, `loco.yaw_des`), 25% of spells deliberately glance at the player's camera instead (`look_point = null`).
  - Walking gets a sideways glance (`look_point` off to the side for 0.6–1.2 s every 2.2–5.5 s) and a per-walk pace variation `_stride` 0.85–1.15.
  - Cadence: initial idle 0.4–2.6 s (was 0.5–3.5), idle after a walk 1.0–3.8 s (was 1.5–5.0), walk timeout `r / (_walk_spd * _stride) * 1.3 + 2.0` (was `r / _walk_spd * 2 + 3`, up to ~23 s).
  - Goals within 2 m of another person are rejected (8 tries) so calm people do not pile up on the same point.
  - Barks unchanged (already sparse: existing `_idle_chat_t` 8–20 s initial / 14–30 s reset, 60% chance, only within 20 m of the camera and out of danger).
  - Headless 90 s observation with the 5 default graybox spawns, no player input — before: idle dummies never actively looked anywhere (`look_point` set 0.0 s/90 s), idle 26–48 s; after: `look_point` active 25–39 s/90 s, body turned 1350–1720°, head turned 2350–3460°, idle 21–33 s, 11–12 mode switches, barks 0–2 per person per 90 s. Panic/flee/cover/peek code untouched.
- **A3 verified, no change:** getup/recovery untouched; sandbox smoke still shows knockdown → get up (606 frames), kneel → stand (193 frames), crawl, roll, bleed-out and "alive on the floor acts" checks passing.
- **W1 done — `war_corpses.gd`:** `MAX_BODIES` 12 → 18, `REACH` 42 → 55; `BODY_LIFE`, `SETTLE_AFTER`, freeze/settle and pause behaviour unchanged. `war_battle.gd` death path still owns nothing in the sim; non-ragdoll deaths keep the collapse pose + blood pool.
- **W2 done — `war_soldier_view.gd` materials/gear:** team uniform is a matte dyed cloth tone (blue `0.13,0.28,0.62`, red `0.64,0.15,0.16`, roughness 0.78) with a soft rim (`rim_enabled`, `rim 0.45`, `rim_tint 0.55`) so the silhouette reads on gray; gear/webbing darker with its own weaker rim; skin warmer (`0.72,0.53,0.41`), gloves slightly lighter, boots/belt darker; white AKM kept but a touch less bright/glossy (wood `0.88,0.86,0.81` matte, steel `0.85,0.87,0.90` roughness 0.40). Added an assault pack + radio + whip antenna merged into the existing carrier mesh (no extra draw call, no new assets, same Rthro/R15 + gear + AKM pipeline).
- **W3/W5 done — `war_soldier_view.gd` pose (all from `u.anim_t`, `u.seed`, sim state — pause-safe, no per-frame allocations):**
  - Idle at ease: slow weight shift (`sin(anim_t*0.62 + seed*2.3)`) through hip sway, torso roll and head, plus a slow head drift (`±14°`, reduced when aiming or walking). Aiming dampens the shift by 55%.
  - Aim: shoulders/head get a slow breathing sway and a slight forward lean.
  - Walk: chest counter-twists `±4°` against the legs and rolls against the hips; low-carry rifle bobs and sways with breath/steps, shouldered rifle drifts slightly.
  - Flinch: 0.34 s with a fast snap + eased recovery (`k^1.5`), added explicit torso case (chest caves, stance dips) next to head/arm/legs.
  - Recoil: kick impulse raised (rifle `0.018→0.024` m, `2.6→3.4°`), still decays with `u.muzzle_t`.
  - Death collapse: 0.76 s; knees buckle first (`buckle` hump in the first 45%), hips drop on a `1-(1-k)^2.2` curve, then the body tips to 86° and limbs go loose; `gun.visible=false`.
  - Verified headless: soldier view idle torso drift 49° cumulative over 4 s (not frozen), paused `sync()` leaves pose identical, death hips y 1.02 → 0.34 → 0.17, materials apply for blue/red.
- **W4 done — `war_battle.gd`:** near-camera (<24 m) bullet hits play a quiet budgeted `squelch` via `FX.play_at` (shares `_impact_voices` cap of 5/frame); deaths raise grunt volume by 3 dB and play a soft low `thud` only when a ragdoll corpse spawned within 28 m; death blood burst 5→7 drops. All existing sounds/pools used, no new assets; `war_sim.gd` untouched.
- **V1/V2/V4 done:** probes above; final headless smokes all green with no `SCRIPT ERROR`: `--core-smoke` 0 failures, `--menu-smoke` 0 failures, `--warsmoke` `passes=80 fails=0` (perf 300 units 6.27 ms/step, was ~6.5), sandbox `--smoke` PASS (0 failures). Pre-existing ObjectDB exit-leak warnings only.
- **V3 (headless) done:** war smoke 80/80 + soldier-view pose probe green; the on-screen look of uniforms/corpses/audio mix in a rendered War match is still left for a real-display check (see Verification → Not verified).
- **UI regression pass after the feel changes (2026-12-24):** no code changes needed. U1 (pause/menu/mode-switch), U2 (aim/xray/readout guards with live AI dummies), and U3 (war HUD counts/pause/speed/selection incl. the deck force-refresh fix) all re-verified: `--core-smoke` 0 fail, `--menu-smoke` 0 fail, `--warsmoke` 80/0, sandbox `--smoke` PASS — 0 `SCRIPT ERROR` lines in every run. The P0/P1/P2 feel changes touch only presentation/physics (dummy CCD, AI cadence, soldier materials/pose, corpse budget, war audio) and leave every HUD/menu code path unchanged.

## Verification (final gate — dummy fall/CCD + war feel pass, 2026-12-24)

Exact commands run from `/mnt/storage/graybox` (Godot 4.8.1, headless unless noted):

- `godot --headless --path . -- --core-smoke` → 24 PASS / 0 FAIL; `CORE SMOKE TEST: 0 failure(s)`.
- `godot --headless --path . -- --menu-smoke` → 18 PASS / 0 FAIL; `MENU SMOKE TEST: 0 failure(s)`.
- `godot --headless --path . -- --warsmoke` → `RESULT passes=80 fails=0` (perf 144 units 2.755 ms/step, 300 units 6.538 ms/step).
- `godot --headless --fixed-fps 60 --path . -- --smoke` → `SMOKE RESULT: PASS (0 failures)`, 50 PASS / 0 FAIL; run twice, identical.
- Parse check: load() of all 63 `res:///**/*.gd` scripts (autoloads registered via a temporary scene run) → 63 total, 0 bad.
- Targeted headless probe (temporary scene, deleted after): `Settings.get_value("ai_on") == true`; dummy `parts` = 15 entries, all `RigidBody3D`, all with `continuous_cd == true`, all kinematic when standing (`freeze=true`, `FREEZE_MODE_KINEMATIC`); war corpse budget constants `MAX_BODIES == 18`, `REACH == 55.0`; `ai.gd` contains `_pick_idle_look` / `_crowded` / `_stride` cadence logic.

All runs: no `SCRIPT ERROR` lines. Only pre-existing `ObjectDB instances were leaked at exit` shutdown warnings (reproduced with fixes reverted earlier, out of scope).

Checked (code/inspection): `scripts/dummy/dummy.gd::_make_part()` sets `continuous_cd = true` for all 15 ragdoll parts; `_go_physical()`/`_sever()`/`_collapse()` only toggle `freeze`, so CCD persists while dynamic; `scripts/dummy/ai.gd` idle glances (`_pick_idle_look`), walk glances, `_stride` 0.85–1.15 pace variation, goal crowding rejection (`_crowded`); `scripts/war/war_corpses.gd` `MAX_BODIES := 18`, `REACH := 55.0`; `scripts/war/war_battle.gd` near-camera (<24 m) bullet hits play a budgeted quiet `squelch` (cap 5/frame), deaths raise grunt volume by 3 dB, `thud` only when a ragdoll corpse spawns within 28 m, death blood burst 5→7 drops.

Not verified: real-display mouse capture/cursor grab; on-screen war soldier/corpse/audio look and feel; actual wall-collision feel of ragdolled dummies by eye (headless probes cover tunneling numerically: 0/72 penetration cases with CCD).

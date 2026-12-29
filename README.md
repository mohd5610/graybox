# GRAYBOX

A first-person gore sandbox built with **Godot 4.8** (GL Compatibility renderer, so it runs both on Linux desktop and in the browser).

Big gray box arena, an AKM rifle, a pump shotgun, grenades, and gray mannequin
"people" made of 15 jointed body parts that walk, stumble, bleed, crawl and get
back up.

## What works right now (v0.1)

- First-person controller: WASD, SHIFT sprint, SPACE jump, mouse look.
- AKM rifle (textured 3D model): 30-round mag, automatic fire, R reload, recoil, spread, muzzle flash, synthesized gunshot.
- People: 15 rigid body parts (head, torso, pelvis, arms, forearms, hands, thighs, shins, feet) connected with joints.
- **Localized damage**: every part has its own HP. Headshots do x2.2, torso x1.15.
- Hits spray blood particles, leave wound marks, drip blood pools on the floor and make the limb flinch (briefly unfreezes so it swings, then hardens again).
- **Dismemberment**: destroying a limb snaps its joint off — limbs below it come with it and fall as one piece.
- **Ragdoll collapse**: destroying the head (decapitation), torso, pelvis or a thigh drops the whole body into a physics ragdoll.
- Headshot = instant decapitation with a neck blood fountain.
- `G` spawns a person in front of you, `X` clears everyone, `ESC` frees the mouse (click to re-capture).

## Controls

| Key | Action |
| --- | --- |
| W A S D | Move |
| Shift | Sprint |
| Space | Jump |
| Mouse | Look |
| Left click | Fire / throw |
| Right click | Aim down sights (rifle, shotgun) |
| R | Reload |
| Ctrl (hold) | Crouch |
| 1 / 2 / 3 | Rifle / shotgun / grenade |
| T | People wander around on their own (on / off) |
| G | Spawn a person in front of you |
| X | Clear all people |
| C | Clean up all blood, splats and gibs |
| B | Gore level: low / normal / extreme / ultra (default ultra) |
| V | Toggle fly mode (noclip spectator camera) |
| Space / Ctrl | Fly up / down (in fly mode) |
| Shift | Fly boost (in fly mode) |
| Mouse wheel | Fly speed (in fly mode) |
| Esc | Pause menu (Resume / Settings / Main Menu) |

## Game modes

The start screen leads to two modes:

- **Sandbox** opens the original first-person graybox map with its existing
  weapons, people and physics sandbox.
- **War** opens a third-person tactical battle on the Gray Box map. Pick Blue
  or Red, an order and a squad size, then place infantry on the ground. Units
  fight from the first spawn, and the HUD tracks score, total casualties and
  the simulation clock. See [War mode](#war-mode) below.

## War mode

The path is PLAY -> War -> Gray Box. The map is a flat tiled gray floor with
light gray and red blocks, a helipad, a ramp and tall dark walls.

### Battle controls

| Input | Action |
| --- | --- |
| Right-drag mouse | Orbit the camera |
| Mouse wheel | Zoom |
| W A S D | Move the player avatar |
| Left-drag | Box select units |
| Left click on ground | Spawn the armed unit, or move the selection |
| Click a unit | Select it |
| 1 - 7 | Pick a weapon category |
| Backspace | Leave the unit list |
| Delete | Remove selected units |
| Ctrl+A | Select all |
| Space | Pause / resume |
| Esc | Cancel placement, then open the menu |

The spawn panel has team (Blue / Red), order (Attack / Defend / Flank),
quantity (x1 / x5 / x10) and one card per unit. Infantry holds the AK-47
rifleman and the shotgun soldier; the other six categories are visible but
locked. Placement stays armed so several squads can be dropped in a row, and
Esc cancels it.

### Simulation

- Fixed timestep, 60 Hz, driven by an accumulator. 0.5x and 2x change how many
  fixed steps run per second, so physics and bullet flight stay identical at
  every speed, and pause simply stops stepping. Bullets freeze in mid-air.
- Bullets are real projectiles with speed, damage, range-based spread and a
  lifetime. They are not hitscan, and they collide with units and geometry.
- Units hold health, team, order, target and weapon. Attack advances toward the
  nearest reachable enemy, Defend holds position; both fire when a target is in
  range with line of sight. Squad members aim at slightly different points so
  they spread out instead of walking in single file.
- Collision, line of sight and bullet hits use analytic axis-aligned boxes for
  the map geometry instead of physics queries, which keeps 100+ units cheap
  (about 4 ms per step at 144 units and 11 ms at 300 units on the test box).
- Bullets, tracers, blood, muzzle flashes, wall holes and blood pools are all
  pooled and capped, and units use a spatial grid for targeting and separation.
- Deaths near the camera spawn a real ragdoll from the sandbox person system:
  the same 15 jointed rigid bodies, muscle tone, wounds, bleeding and blood
  pools the graybox dummies use. The round that killed the soldier knocks the
  body off its feet, roughly one death in five takes the head, and the body
  keeps bleeding where it lies. Pause freezes the ragdolls mid-fall, and a
  resting corpse stops simulating after a few seconds. Twelve ragdolls are
  allowed at once and they age out, so a long fight cannot grow the scene;
  deaths beyond that budget keep the cheap posed collapse. The holes the
  soldier collected while he was alive are carried onto the corpse, so the
  body that drops is the body that was shot, not a fresh one with a single
  wound. A soldier dragging himself along on his belly leaves a trail of blood
  behind him.

### Wounds, cover and soldier AI

Hits land by body zone, worked out from where the round crossed the soldier:
head (2.6x damage), torso (1x), arm (0.6x) and legs (0.72x). An arm hit is
judged from the lateral offset of the impact, so a round that grazes a side
takes the arm rather than the chest, and the sim remembers which arm it was.

- An arm hit costs accuracy and rate of fire, and the soldier stops using the
  foregrip: it holds the rifle one-handed with the hurt arm hanging, with a
  wider cone and a slower trigger. A second arm hit makes it worse.
- A leg hit slows the soldier and gives it a dragging limp, shorter stride and
  a roll in the step.
- Four hits, two leg hits, or health below a third make a soldier wounded. A
  wounded soldier stops advancing, looks for cover on the far side of a block
  that actually breaks line of sight, crouches behind it, and leans out to
  shoot when it has nothing to hit from cover. It re-checks for better cover
  every couple of seconds, and the view shows the crouch, the lean and the
  fire from behind the block.

Soldiers carry a real AKM model rather than a box: correct 0.89 m length,
muzzle at the barrel, magazine and stock where they belong. The rifle is
finished in white -- bone-white furniture and a cool white metal receiver --
so it reads against both team colours at a distance.

The rifle is held, not glued to the hip. Each soldier places the weapon in its
chest frame and then solves a two-bone IK chain for both arms, so the right
glove closes on the pistol grip and the left glove wraps the handguard, with
elbows bent naturally. The pose blends between a low ready carry and a
shouldered aim, dips and rises with breathing, and kicks back with each shot.
A one-armed hit breaks the foregrip and the rifle keeps firing from the hip
with the hurt arm hanging. Gloves are dark leather rather than bare skin.

The soldier itself is a fitted kit instead of slabs: a rounded helmet shell
with brim and night-vision mount, a plate carrier with pouches and shoulder
straps, a belt with buckle, shoulder pads on both upper arms and knee pads on
both shins, all merged into single meshes per piece so the cost stays flat.
Bodies stay blue or red by team. The model is only attached within 24 m of the
camera and drops back to the cheap box beyond 31 m, so 100+ soldiers stay
affordable. Gunfire is played through the shared sound pool with a few voices
per frame, quieter with distance and pitched down for the shotgun, and the
muzzle flash is a soft radial glow rather than a hard square.

### Ammo, roles and squad movement

Every shot spends a round. The AK-47 feeds from a 30-round magazine and the
shotgun from a 6-shell tube; when the magazine runs dry the soldier stops
firing, drops into a crouch and works the reload animation for 2.1 s (2.9 s for
the shotgun) before it can shoot again. Rounds, magazine and reload are all
part of the simulation state, so a pause freezes a reload exactly where it is
and resuming picks it up from the same frame.

Squads are split by a per-soldier seed into assault and support roles. Assault
soldiers push in to about half their weapon range; support soldiers hold back
around three quarters of range with a 15 m floor, so a squad spreads into a
base of fire and a manoeuvre element instead of a single blob. Pairs of
soldiers also bound: one moves while the other keeps its sights up, then they
swap, which is why an advance looks like short leapfrogs rather than a straight
line. Bounding only applies once a soldier has a sight line and is nearly in
range; out of contact they walk in without stopping.

A soldier below about a fifth of its health stops walking upright and crawls:
speed drops to roughly a quarter, the view drops the body low with the rifle
dragged forward, and the shot cone widens. Crawling soldiers still fire, so a
downed man on the floor is still dangerous. Wounds that bad keep bleeding, so a
crawling soldier dies on its own within about twenty seconds.

Nobody gets to camp out of contact forever. An attacking soldier that has gone
three seconds without a sight line on any enemy leaves cover and pushes toward
its target, sidestepping when it walks into a wall. Defending soldiers do not
do this: hold position means hold position, so a defended position has to be
flushed out the hard way.

Every hit also punches a hole in the body you can actually see. The hole is a
round dark core with a bruised red ring around it and, on a torso or thigh, a
short run of blood below it, all projected onto the surface of the part that
was hit so it sits on the mesh instead of floating or hiding behind the vest.
Each soldier keeps its last few holes, oldest recycled first, so a long fight
does not pile up meshes.

Hits now read by the part they land on in the view as well as the sim: a head
hit snaps the head back, an arm hit flails that arm and breaks the grip, a leg
hit buckles the knee. Reloading, crouching, crawling, limping and firing
one-handed all blend on the same skeleton, and the pose work is throttled by
distance, so the extra animation costs little at range.

### Animation and behaviour states

The soldier animation is a parametrised pose system rather than a clip library.
A single function blends joint angles from named inputs - walk phase and speed,
aim pitch, recoil, crouch, limp, one-arm hold, reload phase, crawl, flinch
direction and the death fall - and the combinations of those inputs are what
produce the visible variety. That keeps every state correct at any blend
weight and costs no memory per soldier, which a thousand baked clips would not.

### Terrain, height and routing

The map is not flat any more. Every point on it reports the surface a soldier
could stand on: the floor, the walkable deck above the ramp, or the ramp
itself, which is an analytic slope rather than a stack of steps. Soldiers snap
onto whatever they can step up onto, refuse a step taller than 0.42 m, and fall
with gravity when they walk off a ledge, so the deck is somewhere you can
actually get to and hold.

Movement uses a 43 x 43 navigation grid sampled from the same surfaces, with
A* over it. A soldier that cannot see where it wants to go walks a route
instead: around a block, up the ramp, along the deck. If a route stops making
progress it replans on a budget, so a stuck soldier costs a couple of route
searches a second rather than a frame spike.

### Squad orders

Whatever is selected takes orders from the SQUAD row in the spawn panel:

- Formation: LINE, BOX or WEDGE. The group keeps that shape when it moves,
  oriented on the direction of travel, so a squad arrives as a line across the
  approach instead of a clump.
- Hold fire: the selection stops shooting but keeps aiming, tracking and
  taking cover. Useful for walking a squad into position without starting the
  fight.
- Focus: press it, then click an enemy. The selection hunts that soldier
  specifically, looking for him first even when somebody else is closer, and
  dropping the order if he dies.

Keys: F cycles formation, H toggles hold fire, T arms focus.

### Suppression, frags and blast

Rounds that crack into cover beside a soldier pin him: suppression builds from
nearby impacts and hits, decays once the fire slackens, widens his cone, and
puts him behind cover. A suppressed squad stops shooting straight, which is
what makes a base of fire worth setting up.

Soldiers carry one frag. When an enemy has been out of sight behind cover for
a moment and is between 6 and 21 m away, they lob it: a real ballistic arc
solved for the range, a short fuse, then a 5.2 m blast that damages by
falloff, rattles everyone nearby and throws the familiar dust and fire. Blast
hurts friends at reduced damage, so a frag into a melee is a bad idea.

### Audio

Every sound is synthesised at load, no asset files. Gunfire is distance
attenuated and pitched per shot, the shotgun booms lower. On top of that:
rounds biting concrete, the occasional ricochet whine, the supersonic crack of
a round passing the camera, death grunts, bootfalls for soldiers walking near
the camera, and a looped bed of distant war under the whole battle. Impact,
ricochet, grunt, crack and footstep are played in world space through
positional players, so you hear which side of you the fighting is on.

### Adding a unit

Add an entry to `UNITS` and `WEAPONS` in `scripts/war/war_data.gd` and list
the unit key in its category. The card, spawning, AI and rendering pick it up
with no other changes.

### Tests

- `godot --headless --path . -- --warsmoke` runs 80 simulation checks: data
  integrity, spawning, movement, projectile flight, wall and line-of-sight
  blocking, pause and time scale, selection, casualties, terrain and routing,
  squad orders, frags, suppression, wounds carried onto corpses and
  performance.
- `godot --path . -- --vt --scene all` captures menu, map and battle
  screenshots into `/tmp/shots` (needs a display; use `xvfb-run` on a server).
  Other scenes: `--scene hud`, `click`, `death`, `perf`, `soldier`, `akm`,
  `wounded`, `wounds`, `poses`.
- `godot --headless --path . -- --smoke` runs the sandbox logic suite and
  `godot --headless --path . -- --menu-smoke` walks the front end through
  title, mode select, map picker, War, and back to the menu.
- `godot --headless --path . -- --core-smoke` checks the core contracts: input
  actions, Settings ownership and debounced save, sandbox/War pause through
  FX/Gore, and War's `menu_requested` host routing.

## Weapons

- **AKM rifle**: 30 rounds, automatic, 30 damage per round.
- **Pump shotgun**: 9 pellets of 14 damage in a 3.5° cone, 6 shells, a
  visible pump between shots. Each pellet pushes less than a rifle round,
  but a close blast lands them all at once.
- **Grenade**: thrown, bounces, explodes after 2.5 s. Damage and push fall
  off with distance (6 m radius): close bodies are thrown and torn up,
  people at the edge only stagger.

## Hit & fall reactions

Each person is 15 rigid parts on anatomical **Jolt Physics** joints, driven
by a layered animation system and physical muscles. See `scripts/dummy/` for
the full design and tests.

- **Standing**: a relaxed human stance with breathing, sway and small idle
  gaze shifts; the head and chest softly track the player or where the AI is
  heading, and snap to full attention after a hit. Walking has lagging arm
  swing, shoulder counter-rotation, pelvis/shoulder roll, landing compression,
  a slight bank into turns and a little sideways weight shift. After a hit
  the head and chest turn toward the shooter. Flinch tracks and impact
  springs move the struck chain first and the whip runs down the limbs
  (chest to arm to forearm to hand); heavy torso/head hits also make the
  dummy duck and hunch. The free hand presses on the wound, leg wounds give
  a visible antalgic limp (weight shifted onto the good leg, hip drop, trunk
  list, reduced arm swing), and leg IK keeps both feet planted.
- **Knockdown**: one leg bullet staggers; a second leg hit within 2.5 s
  buckles the knee. Heavy pelvis or torso damage also knocks the dummy down.
  The falling body braces with its muscles: the arms reach for the floor and
  the chin tucks.
- **Get-up**: after about 2 s on the floor the dummy gets up where it lies.
  Face down, it does a push-up, goes onto hands and knees, half kneels and
  stands. Face up, it sits up on its hands, plants its feet, crouches and
  stands. Contacts are planted with IK and never sink into the floor.
- **Death**: muscle tone drains and the body crumples under gravity. A
  headshot drops it in place and it slumps to one side. Corpses still jolt
  when shot. Lethal hits trigger a short slow-mo.
- **Dismemberment**: destroying a limb snaps its joint. The limbs below it
  come off with it, and the severed piece falls as one body.
- **Balance**: people stand on a balance model (capture point). A shove is
  caught with the ankles, then with one or more recovery steps (side-steps
  and cross-over steps for sideways shoves); the arms react to the fall
  direction. A shove too big to catch makes them fall.
- **Hit direction**: bullets push the body the way they travel. A shoulder
  hit turns it, a leg hit makes that knee dip.
- **Knee catch**: a leg that gives way can be caught on one knee; the
  person holds it there and stands again.
- **On the floor**: hurt people curl toward the wound, roll onto their side or
  front, crawl on their elbows (dragging a shot leg), and sometimes fail a
  get-up and sink back down. Shot while getting up, they go back down from
  the pose they're in.
- **Bleeding**: wounds bleed until they clot. Blood loss makes people slower
  and weaker, then they sway, drop to a knee, collapse and bleed out. Moving
  wounded people leave a drip trail; bodies on the floor pool.
- **Walking AI** (`T`): people wander the arena, stand around, avoid walls and
  each other, and run from where shots come from. Leg wounds make them limp;
  a running person shot in the leg trips.
- **Everyone is different**: height (±8%), build and weight, skin shade,
  walking pace, arm swing, posture, stance width, and temperament (normal,
  tough, panicky) that changes how much hits push them, how fast they get
  up and how readily they flee.

Tuning constants live at the top of the person section of `scripts/dummy/dummy.gd` (`LEG_KNOCK_ACCUM`,
`LEG_KNOCK_HITS`, `TORSO_KNOCK_ACCUM`, `DOWN_GETUP_DELAY`, ...). `--showcase`
plays a scripted stagger -> sever -> knockdown -> get-up -> headshot sequence
for render checks.

## Character model

The gray people use the Roblox Rthro R15 dummy (`assets/rthro/T-Pose.fbx`).
It is baked into 15 separate body-part meshes (one per rigid body part, already
posed with arms down, scaled to 1.84 m, facing -Z) by `tools/bake_rthro.gd`:

```bash
~/.local/bin/godot --headless --path . -s tools/bake_rthro.gd   # re-bake after changing the FBX
```

Outputs: `assets/rthro/parts/<part>.res` + `assets/rthro/model.json` (part
positions, sizes and joint pivots). `scripts/dummy/rig.gd` builds the skeleton
and collision shapes from that JSON.

## Editor / flying around

- `godot --editor --path .` opens the project in the Godot editor (the Roblox Studio equivalent).
  The arena and people are generated by code, so the editor's 3D viewport only
  shows the root node; the editor is for editing scripts.
- To fly around the live game like Studio's play-test camera, run `./play.sh`
  and press `V`. Flying keeps collisions off and shooting works.

## Run

```bash
./play.sh                           # play
godot --editor --path .             # open in Godot editor
godot --path .                      # play (if godot is on PATH)
godot --headless --path . --fixed-fps 60 -- --smoke   # logic smoke test
godot --headless --path . --fixed-fps 60 -- --warsmoke  # war mode smoke test
godot --headless --path . -- --menu-smoke               # menu flow smoke test
godot --headless --path . -- --core-smoke               # core contracts smoke test
godot --headless --path . --fixed-fps 60 -- --diag    # ragdoll diagnostics
godot --headless --path . --fixed-fps 60 res://tools/human_motion_bench.tscn   # motion quality bench
godot --headless --path . --fixed-fps 60 res://tools/balance_bench.tscn -- 1 push   # balance / walk bench (push | walk)
```

## Export

No export presets are checked in; create Linux and Web presets in the Godot
editor (Project → Export) first. Then:

```bash
godot --headless --path . --export-release "Linux" build/linux/graybox.x86_64
godot --headless --path . --export-release "Web" build/web/index.html
```

The web build is static files (no threads / no special COOP-COEP headers needed). Serve `build/web/` with any static server.

## Gore

Four tiers cycle with `B`: **LOW**, **NORMAL**, **EXTREME**, **ULTRA**
(default ULTRA). Each tier scales drop count, drop size, mist and gib count,
so LOW is a restrained spray and ULTRA fills the room.

Every bullet throws real blood drops that fly, fall and land: back-spatter at
the entry, a wide cone out of the exit, a tighter fast jet, a fine mist on
big hits and headshots. Drops leave splats on walls (round, directional or a
run that drips down, with satellite spatter around heavy drops), on the floor
and on other people. A cut artery pumps with the heartbeat as a double spurt.
Bodies get painted with blood where they are hit, where it runs down and
where they lie in it; wounds keep soaking and dripping, and a still body
bleeds into a growing pool. People who step in blood leave footprints,
crawling smears a trail, and wounds and severed joints spatter the floor as
they go down.

Grenades, heavy hits and destroyed body parts throw anatomical chunks: a
ruined head sheds brain, skull shards and fat; a torn torso throws wet organs,
gut loops, rib/bone shards and fat; limbs throw meat, fat and bone. Organs
bleed and drip longer than plain meat and splash wider where they land.
Severed limbs show ragged meat caps with lobes, fat flecks and bone shards
poking out, and leave raw, heavily painted skin around the cut. Wound holes
are larger and more varied (six torn variants, up to 64 per body) at higher
tiers. Blood dries over about a minute. Blood that flies into the camera
splats on the screen. Press C to clean up.

## AI

People hear shots (and near misses: they flinch), see bodies fall and hear
explosions. Smart ones find a spot the shooter can't see, crouch behind it,
peek out now and then (brave people more often), and move when you flank
them. Panicky people cower with their hands over their heads. About a quarter
are dumb: they freeze, run into the open, hide on the wrong side, run in
circles or come over to look. When things calm down they go back to walking.

## Files

- `scripts/main.gd` — core host: mode contract, arena, lights, HUD wiring, spawning, pause flow, sandbox input actions.
- `scripts/settings.gd` — autoload `Settings`: single source of truth for saved preferences and default input actions; versioned, debounced `user://settings.cfg`.
- `scripts/player.gd` — FPS controller, AKM viewmodel rifle, hitscan shooting, aim-down-sights (RMB).
- `scripts/dummy/` — the person system, split by responsibility:
  - `dummy.gd` — the jointed mannequin: per-part HP, wounds, state machine, dismemberment and ragdoll.
  - `rig.gd` (`DummyBodyRig`), `joints.gd` (`DummyBodyJoints`) — skeleton layout and anatomical Jolt joints.
  - `animator.gd` (`DummyBodyAnimator`), `muscle_driver.gd` (`DummyMuscleDriver`), `locomotion.gd` (`DummyLocomotion`), `getup.gd` (`DummyGetupMotion`) — human motion.
  - `ai.gd` (`DummyAI`) — hears shots, finds cover, hides / peeks / relocates, dumb variants.
  - `reactions.gd` (`DummyReactions`), `injury.gd` (`DummyInjuryBehavior`) — hit reaction plans and the injury decision layer.
  - `person_gore.gd` (`DummyPersonGore`) — per-person blood: painted skin, arterial spurts, drips, pools, footprints, hands.
  - `audio.gd` (`DummyBodyAudio`), `voice.gd` (`DummyVoiceBank`) — procedural voice and body sounds.
- `scripts/gore.gd` — autoload `Gore`: simulated blood drops, wall / floor / body splats, runs, pools, smears, footprints, gibs, screen blood; `set_paused()`/`clear_all()` core lifecycle hooks.
- `scripts/fx.gd` — autoload: bullet holes, synthesized audio, slow-mo, camera slam; `set_paused()`/`clear_all()` core lifecycle hooks.
- `scripts/game_ui.gd` — menus (title, mode/map select, pause, settings) plus the sandbox HUD inner class: crosshair, hit / kill markers, weapon card, weapon slots, people panel, kill feed, screen blood, key hints.
- `scripts/war/war_data.gd` — weapon, category and unit tables for War mode.
- `scripts/war/war_sim.gd` — fixed-step battle simulation: units, bullets, targeting, collision, casualties.
- `scripts/war/war_battle.gd` — War scene: camera, avatar, input, spawning, selection, time controls; implements the core mode contract (`set_paused`, `close`, `menu_requested`).
- `scripts/war/war_hud.gd` — military HUD: score bar, casualties, spawn panel, category and unit cards.
- `scripts/war/war_soldier_view.gd` — Rthro-based soldier rendering, poses, wounds, death collapse.
- `scripts/war/graybox_map.gd`, `war_fx.gd`, `war_avatar.gd` — map, pooled effects, player avatar.
- `tests/war_smoke.gd`, `tools/visual_test.gd` — War mode simulation tests and the screenshot harness.
- `tools/` — dev-only test scripts (excluded from exports).

## Ideas / next steps

- More weapons (pistol, melee).
- Ballistics: bullets through limbs into the body behind.
- Groups: people who help a wounded person or drag them away.
- Interactive props (crates that topple, glass, barrels).
- Save/spawn presets, "experiment" tools (gravity gun, slow-mo).

## Repository & sync

Source lives at https://github.com/mohd5610/graybox (private). `build/` and
`.godot/` are ignored. Commits made locally are pushed automatically by the
`.git/hooks/post-commit` hook, and a `graybox-sync.timer` user timer polls the
remote every 2 minutes and fast-forwards the local tree when it has no
uncommitted changes. Sync activity is logged in `.git/auto-sync.log`.

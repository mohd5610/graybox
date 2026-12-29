# Dummy feel notebook

Living plan for making the sandbox dummy react, die and read better. Updated whenever we
watch a reference game. Nothing here is implemented unless marked **done**.

## Reference videos

| # | File | Game | Date watched | Takeaway |
|---|------|------|--------------|----------|
| 1 | `/home/mohd/Videos/screenrecording-2026-12-20_10-32-20.mp4` | Roblox night bodycam cop shooter ("HELMET CAM 01", M4A1, green blood, gore censored) | 2026-12-20 | Whole-body hit flash + floating voice barks + break-apart corpse + few big bright blood shapes + slow-mo kill beat |
| 2 | `/home/mohd/Videos/screenrecording-2026-12-20_10-43-24.mp4` | Roblox anatomy/gore sandbox (named AI dummies Mateo/Emil/Jonas/Otto/Rob, purple blood, pistol / throwing knife / crowbar / mace, V: Scan) | 2026-12-20 | Aimed-dummy injury readout + live vitals panel + X-ray organ scan + expressive faces + speech bubbles + out-cold state + saturated pools |
| 3 | `/home/mohd/Videos/screenrecording-2026-12-20_10-48-57.mp4` | Roblox snow-city crime shooter (.357 revolver, purple blood, 37+ kills, cash/XP, witnesses/police) | 2026-12-20 | Big color-coded hit-zone popups (CHEST/HEAD/FACE/RIGHT LEG) + speech bubbles/chips + airborne ragdoll knockback + severed limbs + big purple blot splats + reward popups |

### Ref #1 — how the dummy reacts

- **Hit flash:** every bullet turns the whole NPC solid bright yellow-white for ~2 frames.
  Readable at 15 m in the dark. Each round pulses it again.
- **Stays alive through the burst:** a leg comes off at ~5.6 s and the NPC still staggers and
  yells. Floating world-space text above the head: "Take cover!", "Argh!", "My leg!",
  "Where's that coming from?!", "Watch it!", "Huh?". Yellow = alarm, red = pain; lines stack
  and fade slowly.
- **Chunky dismemberment:** on death the body comes apart into its parts (head, torso, arms,
  legs, shoes), parts fly with the shot's momentum, tumble and settle into a heap lit by the
  flashlight.
- **Gore contrast:** few, big, high-saturation green droplets and floor splats; small splat
  on the hit part. Very readable, not misty.
- **Kill beat:** slow motion + "SLOW MOTION" HUD banner + subtitle ("SOMEBODY SAW THAT.").
- **Lighting:** dark scene, muzzle flash lights the target orange, flashlight pins the NPC.

### Why it feels better than ours

Our dummy already has the systems (pain voice in `dummy/audio.gd` + `dummy/voice.gd`,
knockback, limb severing, slow-mo on collapse at `dummy.gd:2348`, wound paint, craters,
gibs) but they are invisible at a glance:

- No hit flash — a hit is a dark red smudge + hole + squelch on a gray dummy in a gray arena.
- Voice is audio only; no on-screen barks.
- Death is one ragdoll collapse; limbs only detach when part HP runs out, so typical kills
  leave the body intact.
- 9000 tiny dark splats read as "dirty", not "shot".
- Slow-mo is quiet: 0.6 s recover, no HUD cue, no camera push.

### Ref #2 — how the dummy reacts

- **Injury readout (bottom centre):** while aiming at a dummy, yellow line lists the damaged anatomy ("Chest, ribs, left lung, heart", "Right upper arm, ribs, left lung", "Skull, right lung, jaw, broken ribs (right side)"), second line = name + condition + blood: "Mateo · No heartbeat · 97% blood", "Emil · Injured, upright · 98% blood", "Mateo · Out cold · 75% blood", "Emil · Suffocating · 72% blood", "Otto · Dead: brain damage · 88% blood", "Jonas · Dead: bled out · 29% blood".
- **Vitals card (bottom right):** organ silhouette turning orange where damaged; conditions "Bleeding fast", "Bleeding ×2 … ×7", "Drowsy", "Out cold", "Dead"; ECG trace + bpm (0 / 93 / 212 / 217); purple blood bar with % that keeps dropping over time; "17 bullet wounds, aorta hit hardest".
- **X-ray scan overlay (V):** cyan wireframe ribcage, heart, lungs and spine drawn over the torso through the body, with damaged organs highlighted.
- **Expressive faces:** worried neutral face while alive; eyes shut / mouth open when out cold; head and face covered in purple gore when dead.
- **Speech bubbles + status chips:** dark rounded bubble above the head with white text ("Take cover!", "Did you hear that?", "I wonder what is in the crusher today."), and a smaller orange chip for pain/state ("My leg!"). Idle wandering chatter, reacts to gunshots, talks while hurt.
- **Out-cold state:** knockouts drop the dummy into a limp ragdoll (eyes shut) but still alive and revivable (R: Revive, "All dummies revived"); task counter "Knock out 40 dummies: 1/40".
- **Blood look:** white body, saturated purple blood: watercolour soak around each wound, light-purple staining, round droplet splats, and a big flat bright pool that grows under the body; small crisp black bullet holes with tiny rim; a few black debris specks; dried brass casings on the ground.
- **Death posture:** simple limp ragdoll, body stays whole in this clip; the focus is on readable state, not dismemberment.

### Ref #3 — how the dummy reacts

- **Hit-zone popups:** large bold outlined text pops over the target on every hit and names the zone, colour-coded by severity: red "CHEST" / "HEAD" / "HEART", orange "FACE" / "SPINE", yellow "RIGHT LEG". A small green/orange bar sits behind it. Works on standing and downed bodies.
- **Speech bubbles / chips:** dark rounded bubbles above or beside the head: "My leg!", "My back!", "Somebody help!", "Help!... me...", plus panicked bystanders ("Run!") and cops ("Police! Drop it!"). Third clip in a row with spoken barks on screen.
- **Knockback physics:** the revolver round throws the dummy up off its feet with arms flung up, then it crashes down and lies limp; camera bumps with it. Even downed bodies shove and flop when re-hit.
- **Dismemberment:** legs blown off at the thigh, detached pieces lie separately on the snow with purple blood under them; body stays where it fell.
- **Purple blood look:** a few big saturated purple blotches with darker centres on the white torso/back (hand-sized), scattered round drops on snow, soft purple mist puff on heavy hits; small persistent purple spots on the dead body.
- **Reward feedback:** green bills burst out of the body, "+$40" / "+$50" and "+10 XP STREET KILL" popups, streak bar, kill counter, cash ticking up.
- **Crime response:** witnesses scream and call police, "WITNESS SAW YOU" / "CALLING 911" / "WANTED" toasts, cop NPCs arrive with "Police! Drop it!".

## Ideas to add (not voxel style)

Priority: P1 = big feel win, P2 = nice next, P3 = maybe / later. Status: idea / planned / doing / done / dropped.

| # | Idea | Priority | Status | Notes |
|---|------|----------|--------|-------|
| 1 | Per-hit body flash (emissive white-orange pulse on hit part or whole silhouette, ~80–120 ms, re-triggers per round) | P1 | done | Reference does whole model; we could do whole silhouette or hit part + neighbours. Must not wash out blood/wounds permanently. |
| 2 | World-space floating pain/alarm text above the dummy, driven by the existing voice events (`audio.pain()` / `shout()`); yellow alarm, red pain; short lines, 1–2 stacked, slow fade | P1 | done | Realistic wording, not Roblox spam. Needs billboard Label3D or shared HUD overlay projected from head world pos. |
| 3 | Break-apart deaths: heavy hits (head/torso destruction, big damage) split the corpse into the existing body-part rigidbodies / gibs so it ends as a heap instead of always one intact ragdoll | P1 | done | Dummy already supports `part_detached` and severing; tune thresholds + add impulse on death. |
| 4 | Hero gore pass: fewer, larger, brighter droplets/splats on the first hits so impacts read from range; keep pools/drip | P2 | done | Maybe scale existing drops up and raise saturation slightly instead of adding new system. |
| 5 | Stronger kill beat: longer slow-mo with HUD "SLOW MOTION" tag + brief camera punch | P2 | done | `fx.slowmo()` exists; add HUD banner when it fires on a kill. |
| 6 | Hit-stop / tiny freeze on kill or big sever | P3 | done | Optional juice. Implemented as `hold` param in `fx.slowmo()` (0.05 s) + HUD banner. |
| 7 | Muzzle flash / flashlight interplay in sandbox | P3 | dropped | Ref relies on dark+flashlight contrast; our arena is bright gray, so the dark-scene lighting interplay does not apply here. |
| 8 | Aimed-dummy injury readout: name + condition + blood% + list of damaged anatomy regions for whatever dummy the crosshair is on | P1 | done | Ref #2. We already track per-part damage, cavities and death reason; needs anatomy names per part and a crosshair target lookup. |
| 9 | Live vitals readout: bleeding rate (×N), blood volume %, heart rate + ECG line, condition words (Injured / Out cold / Suffocating / Drowsy / Dead: cause) | P2 | done | Ref #2. Could be a compact right-side card like the ref, or merged into HUD. |
| 10 | X-ray scan overlay (toggle key): ribcage, heart, lungs, spine visible through the torso, damaged organs highlighted | P2 | done | Ref #2 (V: Scan). Needs organ proxy meshes inside torso or a screen-space overlay shader on the dummy. |
| 11 | Dummy face expressions by state: neutral/worried, hurt, out cold (eyes shut), dead | P2 | done | Ref #2. Check our current head texture / face setup first. Replaced the dark visor with a box face (eyes, brows, mouth). |
| 12 | Speech-bubble styling for world-space barks + small orange status chip for pain ("My leg!") | P1 | done | Ref #2 confirms the bubble convention from ref #1: dark rounded bubble, white text, chip for state. Folds into idea 2. |
| 13 | Out-cold / unconscious state with revive (limp ragdoll, eyes shut, still alive, vitals ticking) + knockdown counter | P3 | done | Ref #2. We already have knockdown/down poses; this would make some knockouts recoverable. Implemented for hard torso/pelvis/head knocks; F revives. |
| 14 | Injury visual language: small crisp black holes + soak halo + big flat saturated pool growing under a downed body | P2 | done | Ref #2. Relates to idea 4 (hero gore). Blood colour is a setting in the ref; what matters is hole size/rim, halo and pool readability. |
| 15 | Hit-zone callout text: big bold outlined "CHEST" / "HEAD" / "RIGHT LEG" popping at the impact point, colour-coded by severity (red vital/kill zones, orange face/spine, yellow limb), small zone bar | P1 | done | Ref #3. Cheap: map body part + damage vs part HP to zone label + colour; Label3D at hit point, pop + fade. Pairs with idea 8 readout. |
| 16 | Strong ragdoll knockback on heavy rounds: launch off feet, arms flail, crash + slide, camera bump; shove downed bodies too | P1 | done | Ref #3 (revolver). We have `_bullet_push` / `_nudge_upper`; add heavier impulse scaling by damage/weapon and camera kick. |
| 17 | Idle + panic chatter driven by AI: flee and shout "Run!", "Somebody help!", "Help!... me..." after nearby kills; cops "Police! Drop it!" | P2 | done | Refs #1–#3 all have on-screen barks; builds on ideas 2/12. |
| 18 | Reward popups tied to hits/kills: bills burst from the body, "+$40" / "+10 XP" green popups | P3 | dropped | Ref #3. Only if sandbox gets money/XP; the sandbox has no money/XP economy, so reward popups have nothing real to show. |
| 19 | Big saturated blood blotches with darker core on the body + soft mist puff on heavy hits | P2 | done | Refs #2/#3. Relates to ideas 4 and 14: blotches read better than fine speckle. |

### Open questions

- Whole-body flash or just the hit part? (Whole body reads at range, reference does whole body.)
- Floating text: 3D Label3D in world vs. 2D overlay projected from head — which matches our HUD style?
- Should break-apart deaths apply to all gore tiers or only EXTREME/ULTRA?
- Does hero gore need a separate cap so giant drops don't refill the 9000-splat budget?

## Log

- 2026-12-20: Watched ref #1. Wrote initial idea table. (Also fixed decal stretch + crater glare in `scripts/dummy/dummy.gd` earlier today.)
- 2026-12-20: Watched ref #2 (anatomy sandbox). Added ideas 8–14; idea 12 cross-links to idea 2.
- 2026-12-20: Watched ref #3 (snow-city crime shooter). Added ideas 15–19. Common across all three refs: on-screen barks, hit feedback that names the zone, saturated blood shapes, strong physics reaction.
- 2026-12-20: Implemented ideas #1–6 and #8–17, #19 (dropped #7 muzzle/flashlight interplay: bright arena, no dark-scene contrast; dropped #18 reward popups: no money/XP economy in the sandbox).
  - New files: `scripts/dummy/barks.gd` (pooled Label3D bubbles, orange pain chips, hit-zone popups), `scripts/dummy/xray.gd` (cyan no-depth-test organ proxies parented to body parts, damaged regions turn orange).
  - `person_gore.gd`: shader `flash` uniform + `flash_hit()` (0.11 s decay), bigger soak/halo + darker core, big hero drops, mist threshold 26/head, gibs still 50.
  - `dummy.gd`: `person_name` (random NAMES), `anatomy`/`wound_count`, box face with neutral/hurt/out/dead states + blood paint on death, out-cold state (hard torso/pelvis/head knocks ≥60 dmg, ≥55% blood, 3.5–5 s, revivable), voice→bark/chip mapping, zone callouts, damage-scaled knockdown knockback + lift + topple kick, heavier push on downed/dead bodies, `_break_apart()` limbs on vital/blunt kills, `_fx().slowmo(0.24, 0.85, 0.05)`, `condition_text()`, `heart_rate()`, `set_xray()`.
  - `ai.gd`: spoken alarm lines on react, panic "Run!", nearby-death cries, sparse idle chatter near the camera.
  - `fx.gd`: `slowmo(scale, recover_time, hold)` + `slowmo_started` signal. `settings.gd`: `xray` (H) and `revive` (F) actions.
  - `game_ui.gd` Hud: bottom-centre injury readout (top 4 damaged anatomy, name · condition · blood%, F REVIVE when out cold), vitals card (orange-highlighted silhouette, live ECG + BPM, condition, wound count, blood bar), 4-cell population panel, slow-mo banner + subtitle, X-RAY chip, H/F hints. `main.gd`: aim raycast → readout/vitals target, H toggles x-ray on the aimed body, F revives, out-cold counter, killer subtitle, kill/fire camera shake. `player.gd`: shake on person hit.
  - Checks: `--core-smoke` 0 failures, `--smoke` PASS (0 failures), `--woundcheck` OK.

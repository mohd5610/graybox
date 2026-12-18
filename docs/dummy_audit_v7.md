# Dummy system audit — v7 "alive"

Scope: three additions to how a body sounds, feels the floor, and spreads fear,
plus the fixes that testing them forced out. Everything below was run on this
tree; nothing here is claimed from reading the code alone.

## What went in

1. **Procedural voice** (`scripts/voice_bank.gd`, `scripts/body_audio.gd`).
   The game previously had three synthesised sound effects (shot, squelch, thud)
   and no human voice at all. Voice is now built from scratch at runtime: a
   sawtooth glottal source through three normalised bandpass formant sections,
   with vibrato, noise for breath, and a per-sound envelope. Nine sounds —
   grunt, scream, gasp, pant, death rattle, effort, shout, step, step_blood —
   in three voice variants, cached across all bodies, so the game still ships
   no audio files. Each body picks a variant and a pitch from its height, so a
   crowd is not one voice.
2. **Blood-slick footing** (`scripts/locomotion.gd`, `scripts/person.gd`,
   `scripts/dummy_ai.gd`). A foot landing on fresh blood can shoot out from
   under the body: the planted foot slides 0.10–0.27 m along the direction of
   travel, the body loses the support it expected, the balance arms come up and
   the trunk twists. The person smears blood where it happens, plays a wet step,
   and a body with a brain gets a fear spike, a duck, and sometimes decides to
   get to cover. Dry floor grip is exactly 1.0, so normal locomotion is bit-for-
   bit unchanged.
3. **Panic through voice.** A heavy hit that makes a body shout now reports a
   noise at that spot, so people nearby come alert while people across the arena
   only prick up their ears.

## Fixes that came out of testing

* **Downed bodies could lie there doing nothing.** A body that cannot stand
  (severed shin, wrecked legs) kept writhing, and because its own writhing kept
  it above the "settled" speed it never qualified for a floor action until the
  6 s forced timer — and could then draw "rest" again. It now still tries to
  roll or crawl after a short wait, which is also what a hurt person does.
* **A scream only warned people if the screamer had an AI.** The noise report
  was gated on the victim owning a brain, so a passive dummy's cry reached
  nobody. The report is now unconditional.
* **People startled at their own scream.** The AI noise handler had no
  self-exclusion (unlike the hurt/death handler), so the shouter alarmed itself.
  A noise originating within 0.5 m of a body is now ignored by that body.
* **The smoke check called a resting body "frozen".** "A downed person doesn't
  lie frozen" only looked at the state name, so a body that decided to rest
  between floor decisions — which is what a badly hurt person does — counted as
  inert. Probing the exact scenario over twelve seeds showed down stretches of
  6.0 to 12.4 s, and the long ones were rest chains, not freezes. The check now
  treats a get-up, a roll or a new floor decision as activity, which is what it
  meant, and the bound sits above the longest legitimate pause. One smoke run
  shortly after the fix merged into main still failed; its failing check was
  lost to an output filter and eleven further runs on main all passed, so that
  single failure stays recorded here as unexplained rather than fixed.
* **One shout alarmed the whole arena at full strength.** The shout was reported
  with a loudness that put everyone within 22 m at maximum alarm. It is now
  reported so that people within a few metres are fully alert and the raise
  falls off with distance.

## Evidence

| Check | Command | Result |
|---|---|---|
| Voice synthesis | `res://tools/voice_check.tscn` | PASS, 0 failures. 9 sounds × 3 variants, 27 buffers, all with energy and sane peaks; durations right; a scream carries further than a pant; pitch variants differ in zero-crossing rate |
| Voice spectra | cepstral envelope on the rendered buffers | real formant peaks: grunt F1 511 Hz / F2 1416 Hz against a designed 520 / 1300; shout 554 / 1863 against 600 / 1800 |
| Blood slick | `res://tools/slip_bench.tscn` | PASS 10/10 on seeds 1, 7, 42, 999, 5150. Dry floor: 0 slips, grip 1.00. Fresh blood: grip 0.15, 2–3 slips per crossing, balance arms come up (slip_t up to 0.44 s), no NaN, nothing through the floor, body survives |
| Voice panic | `res://tools/distress_bench.tscn` | PASS 6/6 on seeds 1, 7, 42, 999, 2024, 4411. A heavy hit shouts; a body 4 m away goes to 0.98 alarm, one 25 m away only 0.18 |
| Smoke | `-- --smoke` | PASS, 20 consecutive runs (9 on the fix branch, 11 on merged main); one run on main failed and could not be reproduced (see the frozen-check note above) |
| Reaction audit | `res://tools/reaction_audit.tscn` | PLAN_GATE PASS (0 failing plans), INTERRUPT_GATE PASS (worst ratio 1.81, limit 3.0) |
| Balance, push and walk | `res://tools/balance_bench.tscn -- 1234 push|walk` | PASS both |
| Joint limits | `res://tools/joint_limit_check.tscn` | PASS, 0 of 46 cases out of range |
| Human motion | `res://tools/human_motion_bench.tscn -- 7` | PASS, get-up failures 0, mean get-up 3.71 s |
| Stress | `res://tools/stress_bench.tscn -- 20261217` | 32 bodies 10.9–11.6 ms per frame median across runs (66–70% of budget), no NaN, no explosion, nothing through the floor |
| Recovery | `res://tools/recovery_bench.tscn -- 424242` | PASS, 0 failures, and 0 failures on seeds 1, 2, 3, 99, 777 as well |
| Injury behaviour | `-s res://tools/injury_behavior_bench.gd` | 0 failures |

Visual and audible evidence:

* `slip_on_blood.mp4` — a body jogging onto a pool of fresh blood, its foot
  going out, the stumble caught, and the blood trails it leaves.
* `voice_and_reaction.mp4` — one body taking hits, with the recorded game audio,
  so the voice can be heard rather than only measured.

## Performance

Stress went from about 0.31 ms per body to 0.34 ms per body with voice and
footing checks in place, which is 66–70% of the 32-body budget across runs. Voice buffers are
synthesised lazily on first use and shared between all bodies through a static
cache, so a crowd pays for each sound once. That first synthesis measured
6.75 ms per buffer in one run and 11.08 ms in another on a busy machine; it is a
one-time cost per sound per session.

## What is not verified, and known limits

* A slip never puts a body all the way down. The balance system always catches
  it. That is defensible (people do catch themselves) but a severe slip at a run
  should sometimes end on the floor, and that path does not exist yet.
* The blood that makes the floor slick is only the pooled blood a badly bleeding
  body leaves behind; a thin smear does not reduce grip. Whether that reads
  correctly in play has only been checked in the two clips above.
* The AI still raises a minimum of 0.2 alarm from a noise at any distance (a
  pre-existing property of the noise model), so a distant shout is a small
  alert rather than silence. Only the falloff is new.
* Nothing here was tested with a real audio device: all runs used the dummy
  audio driver, so mixing, spatialisation and clipping on real hardware are
  unverified. The audio in the clip is what the engine's movie writer captured.
* Pre-existing and unchanged: joint-limit overshoot in the human motion bench
  (upperarm_r, in a dead pose), the 9-instance ObjectDB leak warning at exit,
  and the bimodal death travel noted in v6.

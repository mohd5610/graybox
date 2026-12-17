extends RefCounted
## Per-body voice and body sound: pain, screams, breathing, footsteps.
##
## The person owns one of these; it decides which sound a moment calls for,
## throttles it so a body taking a burst of fire does not stack six screams,
## and plays it from a small pool of positional players at the head.
##
## Everything it plays is synthesised by voice_bank.gd, so the game ships no
## audio files at all. Each body gets its own pitch and one of three voice
## variants from its height, so a crowd does not sound like one person.

const Bank := preload("res://scripts/voice_bank.gd")

const POOL := 5
const TICK_HZ := 25.0
const MAX_DIST := 28.0

## Cooldowns per sound: the minimum gap before the same sound can play again.
const COOLDOWN := {
	"grunt": 0.32, "scream": 1.9, "gasp": 1.1, "pant": 0.9, "rattle": 99.0,
	"effort": 0.9, "shout": 3.5, "step": 0.11, "step_blood": 0.11,
}

var p
var variant := 1
var pitch := 1.0
var players: Array = []
var _next := 0
var _cd: Dictionary = {}
var _t := 0.0
var _acc := 0.0
var _pant_t := 0.0
var _breath_t := 0.0
var events: Dictionary = {}      # name -> times played (tests read this)
var last_sound := ""
var last_pos := Vector3.ZERO
var audible := true              # benches can switch it off by setting false

func _init(person) -> void:
	p = person
	# shorter bodies have shorter tracts: a higher voice
	variant = 2 if p.height < 0.97 else (0 if p.height > 1.03 else 1)
	pitch = clampf(1.0 + (1.0 - float(p.height)) * 0.85, 0.9, 1.1)
	pitch *= p.rng.randf_range(0.96, 1.05)

## Called from Person._ready once the body is in the tree.
func attach() -> void:
	if not p.is_inside_tree():
		return
	for i in POOL:
		var pl := AudioStreamPlayer3D.new()
		pl.top_level = true          # follow the head, not the person node
		pl.unit_size = 2.4
		pl.max_distance = MAX_DIST
		pl.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		pl.panning_strength = 0.55
		pl.bus = "Master"
		p.add_child(pl)
		players.append(pl)
	for n in COOLDOWN:
		_cd[n] = 0.0

func count(name: String) -> int:
	return int(events.get(name, 0))

# ---------------------------------------------------------------- events

## A round landed. Light hits mostly do not make a person cry out.
## Returns the name of the sound played ("" if none), so the host can react to
## a particular kind of cry (a shout carries and warns other people).
func pain(dmg: float, part: String) -> String:
	if not audible or p.dead:
		return ""
	if part == "head" or dmg >= 28.0:
		if play("scream", _vol(dmg, -3.0), 1.0):
			return "scream"
	if dmg >= 12.0:
		if play("grunt", _vol(dmg, -2.0), p.rng.randf_range(0.95, 1.06)):
			return "grunt"
	# a graze makes some people shout instead of grunt
	if dmg >= 6.0 and p.rng.randf() < 0.5:
		if play("shout", -8.0, p.rng.randf_range(0.95, 1.05)):
			return "shout"
	if dmg >= 4.0 and p.rng.randf() < 0.45:
		if play("grunt", -9.0, p.rng.randf_range(0.9, 1.1)):
			return "grunt"
	return ""

## A cry for help / a shout of alarm: heard by the AI as a noise event.
func shout() -> bool:
	return play("shout", -4.0, p.rng.randf_range(0.95, 1.05))

func death() -> void:
	if not audible:
		return
	_cd["rattle"] = 0.0
	play("rattle", -2.0, p.rng.randf_range(0.92, 1.02))

func effort(kind := "") -> void:
	var v := -6.0 if kind == "crawl" else -4.0
	play("effort", v, p.rng.randf_range(0.94, 1.06))

## A foot just landed. `blood` 0..1 says how wet the ground is there.
func step(blood: float) -> void:
	if not audible:
		return
	if blood > 0.25:
		play("step_blood", -10.0 + blood * 4.0, p.rng.randf_range(0.9, 1.05))
	else:
		play("step", -14.0, p.rng.randf_range(0.88, 1.08))

# ---------------------------------------------------------------- per tick

## Breathing. A hurt or exhausted body pants; a calm one is silent.
func tick(dt: float) -> void:
	# breathing and cooldowns run on their own slow clock: 25 Hz is plenty and
	# it keeps a crowd of bodies from spending its frame budget on voice
	# bookkeeping every single frame
	_acc += dt
	if _acc < 1.0 / TICK_HZ:
		return
	dt = _acc
	_acc = 0.0
	_t += dt
	for k in _cd:
		if _cd[k] > 0.0:
			_cd[k] = maxf(0.0, _cd[k] - dt)
	if p.dead or not audible:
		return
	var b: float = clampf(float(p.blood), 0.0, 1.0)
	var exertion := clampf((0.72 - b) / 0.42, 0.0, 1.0)
	var speed := 0.0
	if p.loco != null:
		speed = (p.loco.com_v as Vector3).length()
	if speed > 2.6:
		exertion = maxf(exertion, clampf((speed - 2.6) / 1.4, 0.0, 1.0))
	if exertion <= 0.02:
		return
	_pant_t -= dt
	if _pant_t > 0.0:
		return
	# faster and louder the more starved the body is
	_pant_t = lerpf(1.9, 0.62, exertion) * p.rng.randf_range(0.85, 1.2)
	if p.personality == "panicky":
		_pant_t *= 0.75
	play("pant", lerpf(-18.0, -7.0, exertion), p.rng.randf_range(0.92, 1.08))

func _vol(dmg: float, base: float) -> float:
	return base + clampf(dmg / 40.0, 0.0, 1.0) * 6.0

# ---------------------------------------------------------------- playback

func play(sound: String, vol_db: float, pitch_mul: float) -> bool:
	if not audible:
		return false
	if _cd.has(sound) and float(_cd[sound]) > 0.0:
		return false
	if players.is_empty():
		return false
	var pl: AudioStreamPlayer3D = _pick()
	if pl == null:
		return false
	pl.stream = Bank.stream(sound, variant)
	pl.volume_db = vol_db
	pl.pitch_scale = pitch * pitch_mul * p.rng.randf_range(0.97, 1.03)
	pl.global_position = _head_pos()
	pl.play()
	if _cd.has(sound):
		_cd[sound] = float(COOLDOWN[sound])
	events[sound] = int(events.get(sound, 0)) + 1
	last_sound = sound
	last_pos = pl.global_position
	return true

func _pick() -> AudioStreamPlayer3D:
	for i in POOL:
		var idx := (_next + i) % players.size()
		var pl: AudioStreamPlayer3D = players[idx]
		if not pl.playing:
			_next = (idx + 1) % players.size()
			return pl
	return null       # all busy: drop the sound rather than cut another

func _head_pos() -> Vector3:
	if p.parts.has("head"):
		var h: Node3D = p.parts["head"]
		return h.global_position + Vector3.UP * 0.08
	return p.global_position + Vector3.UP * 1.5

## Total sounds played (tests).
func total() -> int:
	var t := 0
	for k in events:
		t += int(events[k])
	return t

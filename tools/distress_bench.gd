extends Node3D
## Voice panic bench.
##
##   godot --headless --path . res://tools/distress_bench.tscn [-- seed]
##
## A body takes a heavy hit and cries out. Checks that:
##   * a heavy hit really does make it shout (the sound comes out at all)
##   * people standing near it come alert because of that shout
##   * the alarm falls off with distance, so one scream does not put the whole
##     arena into the same panic
##   * the injured body survives the test, so nothing here is a death reaction
##
## The shout is the only thing that raises alarm in this scene: nobody can see
## a shooter (there is none) and no other body event is reported.

const PERSON := preload("res://scripts/dummy/dummy.gd")

const NEAR := 4.0
const FAR := 25.0
const HIT_DMG := 6.5           # enough for a cry of pain, not a killing wound
const HIT_GAP := 0.1
const MAX_HITS := 40           # the shout is a coin toss per hit; this is safe
const SETTLE := 1.0
const WAIT_AFTER := 0.5

var victim
var near_one
var far_one

var t := 0.0
var t_phase := 0.0
var phase := "settle"
var failures := 0
var checks := 0

var hits := 0
var hit_t := 0.0
var alarm_near0 := 0.0
var alarm_far0 := 0.0
var alarm_near := 0.0
var alarm_far := 0.0
var fear_near := 0.0
var nan_hits := 0

func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	seed(int(args[0]) if args.size() > 0 else 4411)

	var floor_body := StaticBody3D.new()
	add_child(floor_body)
	var col := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = Vector3(200, 0.5, 200)
	col.shape = bs
	col.position.y = -0.25
	floor_body.add_child(col)

	victim = _spawn(Vector3.ZERO, false)
	near_one = _spawn(Vector3(NEAR, 0.0, 0.0), true)
	far_one = _spawn(Vector3(FAR, 0.0, 0.0), true)

func _spawn(pos: Vector3, brain: bool):
	var p = PERSON.new()
	p.position = pos
	p.ai_enabled = brain
	add_child(p)
	return p

func _physics_process(delta: float) -> void:
	t += delta
	t_phase += delta
	_watch()
	match phase:
		"settle":
			if t_phase > SETTLE:
				alarm_near0 = _alarm(near_one)
				alarm_far0 = _alarm(far_one)
				phase = "hurt"
				t_phase = 0.0
		"hurt":
			if victim.audio != null and victim.audio.count("shout") > 0:
				phase = "after"
				t_phase = 0.0
			elif t_phase > HIT_GAP and hits < MAX_HITS:
				_hit_victim()
				t_phase = 0.0
			elif hits >= MAX_HITS:
				_finish()
		"after":
			if t_phase > WAIT_AFTER:
				_finish()

func _hit_victim() -> void:
	hits += 1
	var part := "forearm_l" if hits % 2 == 0 else "forearm_r"
	if not victim.parts.has(part):
		return
	var rb: RigidBody3D = victim.parts[part]
	victim._hurt(part, rb.global_position, Vector3.FORWARD, HIT_DMG)

func _watch() -> void:
	for p in [victim, near_one, far_one]:
		if p == null or not is_instance_valid(p):
			continue
		for pname in p.parts:
			var rb = p.parts[pname]
			if not is_instance_valid(rb):
				continue
			var pos: Vector3 = rb.global_position
			if is_nan(pos.x) or is_nan(pos.y) or is_nan(pos.z):
				nan_hits += 1

func _alarm(p) -> float:
	if p == null or p.ai == null:
		return 0.0
	return float(p.ai.alarm)

func _finish() -> void:
	if phase == "done":
		return
	phase = "done"
	alarm_near = _alarm(near_one)
	alarm_far = _alarm(far_one)
	if near_one != null and near_one.ai != null:
		fear_near = float(near_one.ai.fear)
	var shouts := 0
	if victim.audio != null:
		shouts = victim.audio.count("shout")

	_check(shouts >= 1, "heavy_hit_makes_it_shout", "shouts=%d hits=%d" % [shouts, hits])
	_check(not victim.dead, "victim_survives_the_test", "dead=%s hits=%d" % [str(victim.dead), hits])
	_check(alarm_near0 < 0.05 and alarm_far0 < 0.05, "starts_calm",
		"near=%.2f far=%.2f" % [alarm_near0, alarm_far0])
	_check(alarm_near > 0.5, "nearby_person_hears_it", "alarm=%.2f" % alarm_near)
	_check(alarm_near > alarm_far + 0.15, "alarm_falls_off_with_distance",
		"near=%.2f far=%.2f" % [alarm_near, alarm_far])
	_check(nan_hits == 0, "no_nan", "hits=%d" % nan_hits)

	print("DISTRESS_BENCH_RESULT failures=%d checks=%d shouts=%d hits=%d near=%.2f far=%.2f fear=%.1f" % [
		failures, checks, shouts, hits, alarm_near, alarm_far, fear_near])
	get_tree().quit(0 if failures == 0 else 1)

func _check(ok: bool, name: String, detail: String) -> void:
	checks += 1
	if ok:
		print("DISTRESS_BENCH PASS %s %s" % [name, detail])
	else:
		failures += 1
		print("DISTRESS_BENCH FAIL %s %s" % [name, detail])

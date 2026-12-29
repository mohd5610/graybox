extends Node3D
## Recovery decision bench.
##
##   godot --headless --path . --fixed-fps 60 res://tools/recovery_bench.tscn -- [seed]
##
## Part 1 asks the decision layer what a downed body would do, many times over,
## for states that differ only in what is wrong with it. That shows the choice
## follows the injury instead of a coin flip: a body with wrecked legs must never
## pick standing, one under a low ceiling must essentially never pick it either,
## and one face down with a dragging leg must crawl.
##
## Part 2 is physical: a body is knocked over for real and has to get up, and a
## second run repeats it with a severed lower leg, where it must never attempt to
## stand. (The low-ceiling case is covered at the decision layer only: placing an
## obstacle over a body that has just landed races the body's own first decision,
## so a physical version of it would not be a fair test.)
##
## Every expected result is printed as PASS or FAIL so this can be read at a
## glance, and the sampled shares are printed so the numbers are on the record.

const PERSON := preload("res://scripts/dummy/dummy.gd")

const SAMPLES := 400
const MAX_SPEED := 120.0
const MIN_Y := -2.0

var seed_v := 424242
var people: Array = []
# Part 2 state
var phase := "start"
var case_i := -1
var frames := 0
var actions: Array = []
var last_kind := ""
var stood := false
var body = null
var nan_hits := 0
var explosions := 0
var fell_through := 0
var failures := 0

func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0 and args[0].is_valid_int():
		seed_v = int(args[0])
	seed(seed_v)
	var g := StaticBody3D.new()
	add_child(g)
	var c := CollisionShape3D.new()
	var b := BoxShape3D.new()
	b.size = Vector3(200, 0.5, 200)
	c.shape = b
	c.position.y = -0.25
	g.add_child(c)

func _check(ok: bool, what: String, detail: String) -> void:
	if ok:
		print("RECOVERY_BENCH PASS %s %s" % [what, detail])
	else:
		failures += 1
		print("RECOVERY_BENCH FAIL %s %s" % [what, detail])

# ---------------------------------------------------------------- part 1

## A body with everything intact, plenty of room, nothing dragging.
func _state(legs := true, weak := false, drag := "", prone := false, room := 9.0,
		tries := 0, missing := []) -> Dictionary:
	return {"legs": legs, "weak": weak, "drag": drag, "prone": prone, "room": room,
		"tries": tries, "missing": missing}

func _sample(st: Dictionary, n := SAMPLES) -> Dictionary:
	var p = PERSON.new()
	add_child(p)
	p.rng.seed = 991
	p._getup_tries = int(st.tries)
	for part in st.missing:
		p.part_detached[part] = true
	var out := {"getup": 0, "crawl": 0, "roll": 0, "rest": 0}
	for i in n:
		var pick: String = p._choose_recovery(st.legs, st.weak, st.drag, st.prone, st.room)
		out[pick] = int(out.get(pick, 0)) + 1
	p.queue_free()
	return out

func _pct(d: Dictionary, k: String, n := SAMPLES) -> float:
	return float(d.get(k, 0)) / float(n) * 100.0

func _run_decisions() -> void:
	# 1. a whole, strong body with room above gets up
	var a := _sample(_state())
	var pa := _pct(a, "getup")
	_check(pa >= 95.0, "whole_body_gets_up", "getup=%.0f%% crawl=%.0f%% roll=%.0f%% rest=%.0f%%" % [pa, _pct(a, "crawl"), _pct(a, "roll"), _pct(a, "rest")])
	# 2. a body whose legs are wrecked must never choose to stand
	var b := _sample(_state(false, false, "r", false, 9.0, 0, ["shin_r"]))
	var pb := _pct(b, "getup")
	_check(pb < 0.5, "wrecked_leg_never_stands", "getup=%.1f%% roll=%.0f%% crawl=%.0f%% rest=%.0f%%" % [pb, _pct(b, "roll"), _pct(b, "crawl"), _pct(b, "rest")])
	# 3. a body under something low must essentially never stand into it
	var c := _sample(_state(true, false, "", false, 0.55))
	var pc := _pct(c, "getup")
	_check(pc < 8.0, "low_ceiling_does_not_stand", "getup=%.1f%% roll=%.0f%% rest=%.0f%%" % [pc, _pct(c, "roll"), _pct(c, "rest")])
	# 4. face down with a leg dragging behind: crawl
	var d := _sample(_state(false, false, "r", true, 9.0, 0, ["shin_r"]))
	var pd := _pct(d, "crawl")
	_check(pd >= 60.0, "prone_drag_leg_crawls", "crawl=%.0f%% rest=%.0f%% getup=%.1f%%" % [pd, _pct(d, "rest"), _pct(d, "getup")])
	# 5. a weak body that keeps failing to get up leans on the other options
	# instead of hammering the same attempt forever
	var f0 := _sample(_state(true, true))
	var f3 := _sample(_state(true, true, "", false, 9.0, 3))
	var p0 := _pct(f0, "getup")
	var p3 := _pct(f3, "getup")
	_check(p3 < p0, "repeated_failure_backs_off", "getup=%.0f%% roll=%.0f%% rest=%.0f%% after 3 failures, vs getup=%.0f%% roll=%.0f%% rest=%.0f%% fresh" % [p3, _pct(f3, "roll"), _pct(f3, "rest"), p0, _pct(f0, "roll"), _pct(f0, "rest")])

# ---------------------------------------------------------------- part 2

func _clear() -> void:
	for p in people:
		if is_instance_valid(p):
			p.queue_free()
	people.clear()

func _spawn() -> void:
	body = PERSON.new()
	add_child(body)
	body.position = Vector3(0, 0, 0)
	body.rotation.y = 0.0
	body.ai_enabled = false
	people.append(body)

func _physics_process(_delta: float) -> void:
	frames += 1
	match phase:
		"start":
			if case_i < 0:
				_run_decisions()
			case_i += 1
			if case_i > 1:
				print("RECOVERY_BENCH_RESULT failures=%d cases=2 nan=%d explode=%d fell_through=%d" % [failures, nan_hits, explosions, fell_through])
				get_tree().quit(0 if failures == 0 else 1)
				return
			_clear()
			phase = "spawn"
		"spawn":
			_spawn()
			if case_i == 1 and is_instance_valid(body):
				# the state a severed lower leg leaves behind: no shin to stand
				# on, so a get-up has nothing to push against
				body.part_detached["shin_r"] = true
				body.can_get_up = false
			actions.clear()
			last_kind = ""
			stood = false
			frames = 0
			phase = "settle"
		"settle":
			if frames > 30:
				# knock it over for real
				if is_instance_valid(body) and body.loco != null:
					body.loco.push(Vector3(2.4, 0.0, 0.4))
				frames = 0
				phase = "fall"
		"fall":
			_check_body()
			if is_instance_valid(body) and body.state == "down":
				frames = 0
				phase = "watch"
		"watch":
			_check_body()
			# record which floor action it picks (a roll does not change state,
			# so it is watched through its timer)
			if is_instance_valid(body) and body._roll_t > 0.0 and last_kind != "roll":
				last_kind = "roll"
				actions.append("roll")
			if is_instance_valid(body) and body.state == "getup":
				var kind: String = body._floor_kind
				if kind != "" and kind != last_kind:
					last_kind = kind
					actions.append(kind)
					if kind == "getup":
						stood = true
			if frames > 60 * 9:
				if case_i == 0:
					_check(stood, "open_floor_gets_up", "actions=%s stood=%s" % [str(actions), stood])
				else:
					_check(not stood, "severed_shin_never_stands", "actions=%s stood=%s" % [str(actions), stood])
					_check(actions.size() > 0, "severed_shin_keeps_trying", "actions=%s" % [str(actions)])
				phase = "start"

func _check_body() -> void:
	if not is_instance_valid(body):
		return
	for pname in body.parts:
		var rb = body.parts[pname]
		if not is_instance_valid(rb):
			continue
		var pos: Vector3 = rb.global_position
		if is_nan(pos.x) or is_nan(pos.y) or is_nan(pos.z):
			nan_hits += 1
			continue
		if pos.y < MIN_Y:
			fell_through += 1
		if (rb.linear_velocity as Vector3).length() > MAX_SPEED:
			explosions += 1

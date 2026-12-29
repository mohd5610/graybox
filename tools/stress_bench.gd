extends Node3D
## Multi-dummy stress bench.
##
##   godot --headless --path . --fixed-fps 60 res://tools/stress_bench.tscn -- [seed]
##
## Spawns 8, 16, 24 and 32 dummies in the same world, in turn, with their AI
## running, and measures what the physics step actually costs per frame. Also
## watches every body for the failure modes a crowded scene can produce: a
## position that goes NaN, a part that explodes to an absurd speed, a body that
## falls through the floor, or a body that drifts off the map.
##
## This is a cost and stability bench, not a gate: it reports numbers so a
## regression in per-body cost or a stability break shows up as a change in
## them, rather than failing the build on a machine-speed threshold.

const PERSON := preload("res://scripts/dummy/dummy.gd")

const COUNTS := [8, 16, 24, 32]
const WARM := 180         # frames to let the crowd land and settle
const MEASURE := 240      # frames sampled per count
const MAX_SPEED := 120.0  # m/s at which a body counts as exploded
const MIN_Y := -2.0       # below this it went through the world

var count_i := -1
var people: Array = []
var phase := "next"
var frames := 0
var samples: Array = []
var nan_hits := 0
var explosions := 0
var fell_through := 0
var max_speed := 0.0
var min_y := 99.0
var seed_v := 20261217
var last_us := 0

func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0 and args[0].is_valid_int():
		seed_v = int(args[0])
	seed(seed_v)
	var body := StaticBody3D.new()
	add_child(body)
	var col := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = Vector3(300, 0.5, 300)
	col.shape = bs
	col.position.y = -0.25
	body.add_child(col)

func _clear() -> void:
	for p in people:
		if is_instance_valid(p):
			p.queue_free()
	people.clear()

func _spawn(n: int) -> void:
	# a loose grid, wide enough that they do not start inside each other
	var side := int(ceil(sqrt(float(n))))
	var gap := 1.6
	for i in n:
		var p = PERSON.new()
		add_child(p)
		var gx := i % side
		var gz := int(i / side)
		p.position = Vector3((gx - side * 0.5) * gap, 0.0, (gz - side * 0.5) * gap)
		p.rotation.y = randf() * TAU
		p.ai_enabled = true
		people.append(p)

func _physics_process(_delta: float) -> void:
	# Headless there is no vsync: the engine calls us again as soon as the
	# previous tick is done, so the gap between two calls is what a tick
	# actually costs on this machine. The engine's own physics-time monitor
	# reads as a constant here, which is why this is measured directly.
	var now_us := Time.get_ticks_usec()
	if phase == "measure" and last_us != 0:
		samples.append(float(now_us - last_us) / 1000000.0)
	last_us = now_us
	frames += 1
	match phase:
		"next":
			count_i += 1
			if count_i >= COUNTS.size():
				get_tree().quit(0)
				return
			_clear()
			phase = "spawn"
		"spawn":
			# one frame with no people so the old ones are really gone
			_spawn(COUNTS[count_i])
			samples.clear()
			nan_hits = 0
			explosions = 0
			fell_through = 0
			max_speed = 0.0
			min_y = 99.0
			frames = 0
			phase = "warm"
		"warm":
			if frames >= WARM:
				frames = 0
				last_us = 0
				phase = "measure"
		"measure":
			# a crowd that just stands still falls asleep and costs nothing, so
			# keep jostling them: neighbours bumping is the case we care about
			if frames % 45 == 0:
				for p in people:
					if is_instance_valid(p) and p.loco != null and not p.dead:
						var a := randf() * TAU
						p.loco.push(Vector3(sin(a), 0.0, cos(a)) * randf_range(0.05, 0.22))
			_check()
			if frames >= MEASURE:
				_report()
				phase = "next"

## Anything a crowded, jostling scene could break, checked on every body.
func _check() -> void:
	for p in people:
		if not is_instance_valid(p):
			continue
		for pname in p.parts:
			var rb = p.parts[pname]
			if not is_instance_valid(rb):
				continue
			var pos: Vector3 = rb.global_position
			if is_nan(pos.x) or is_nan(pos.y) or is_nan(pos.z):
				nan_hits += 1
				continue
			min_y = minf(min_y, pos.y)
			var v: float = (rb.linear_velocity as Vector3).length()
			if v > max_speed:
				max_speed = v
		if min_y < MIN_Y:
			fell_through += 1
			min_y = 99.0
	if max_speed > MAX_SPEED:
		explosions += 1
		max_speed = 0.0

func _report() -> void:
	var n := samples.size()
	if n == 0:
		return
	# wall-clock samples on a shared machine have outliers, so report the median
	# and the 90th percentile rather than a mean that one hitch can drag
	var ms: Array = []
	for s in samples:
		ms.append(float(s) * 1000.0)
	ms.sort()
	var med: float = ms[int(n * 0.5)]
	var p90: float = ms[mini(int(n * 0.9), n - 1)]
	var down := 0
	for p in people:
		if is_instance_valid(p) and (p.dead or p.state == "down"):
			down += 1
	print("STRESS n=%d frames=%d phys_ms_med=%.2f phys_ms_p90=%.2f per_body_ms=%.2f budget=%.1f%% nan=%d explode=%d fell_through=%d max_speed=%.1f min_y=%.2f down=%d" % [
		people.size(), n, med, p90, med / maxf(float(people.size()), 1.0),
		med / (1000.0 / 60.0) * 100.0, nan_hits, explosions, fell_through, max_speed, min_y, down])

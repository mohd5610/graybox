extends Node3D
## Physics corpses for War mode.
##
## A War death used to be a hand-posed collapse. This spawns the sandbox
## person instead: the same 15 jointed rigid bodies, muscle tone and gore, so a
## soldier falls with the round that killed it, braces, crumples and bleeds out
## on the floor exactly like the graybox dummy does.
##
## Cost is the reason this is a budget, not a rule: only deaths near the camera
## become ragdolls, only a handful exist at once, and the rest keep the cheap
## posed collapse. Bodies age out so a long fight cannot grow the scene.

const PersonScript = preload("res://scripts/dummy/dummy.gd")

const MAX_BODIES := 18
const BODY_LIFE := 26.0
const SETTLE_AFTER := 7.0        ## seconds before a resting body stops simulating
const REACH := 55.0              ## only deaths this close to the camera ragdoll
const TEAM_TINT := {
	"blue": Color(0.16, 0.36, 0.92),
	"red": Color(0.86, 0.17, 0.19),
}

var enabled := true             ## false turns ragdolls off (perf comparisons)
var bodies: Array = []           # [{node, age, paused_freezes}]
var spawned := 0                 # total ragdolls built this match (for tests)
var _rng := RandomNumberGenerator.new()

func _init() -> void:
	_rng.randomize()

## True when a death at this point is worth a real ragdoll.
func wants(pos: Vector3, cam_pos: Vector3) -> bool:
	return enabled and cam_pos.distance_to(pos) <= REACH and bodies.size() < MAX_BODIES

## Build a corpse at a soldier's death spot and kill it with the round that
## did it. `zone` decides which part takes the hit: a head hit decapitates,
## a torso hit folds the body over the impact.
func spawn(pos: Vector3, yaw: float, team: String, dir: Vector3, zone := "torso", force := 1.0, wounds: Array = []) -> Node3D:
	while bodies.size() >= MAX_BODIES:
		_drop(0)
	var p: Node3D = PersonScript.new()
	p.configure(_rng.randi())
	p.tint = TEAM_TINT.get(team, Color(0, 0, 0, 0))
	p.ai_enabled = false
	p.position = Vector3(pos.x, pos.y, pos.z)
	p.rotation.y = yaw
	add_child(p)
	var d: Vector3 = dir.normalized() if dir.length() > 0.01 else Vector3.FORWARD
	var chest := 1.62 if zone == "head" else 1.22
	var hit: Vector3 = Vector3(pos.x, pos.y + chest, pos.z) - d * 0.22
	p.take_hit(zone, hit, d, 400.0, 2.8 * force)
	# the holes the soldier collected while he was still standing stay on the
	# body; without this the corpse arrives with only the killing wound and the
	# firefight he just lost is erased from him
	for w in wounds:
		p.mark_wound(w.get("part", "torso"), w.get("point", pos + Vector3(0, 1.2, 0)), w.get("dir", d), w.get("damage", 34.0))
	bodies.append({"node": p, "age": 0.0})
	spawned += 1
	return p

## Age corpses out. Called with real time so a body keeps settling while the
## battle runs at 0.5x.
func step(dt: float) -> void:
	var i: int = bodies.size() - 1
	while i >= 0:
		var b: Dictionary = bodies[i]
		b.age = float(b.age) + dt
		if not is_instance_valid(b.node) or float(b.age) > BODY_LIFE:
			_drop(i)
		elif float(b.age) > SETTLE_AFTER and not bool(b.get("settled", false)):
			# Once the body has come to rest there is nothing left to simulate:
			# freezing it keeps the corpse on screen for free.
			b["settled"] = true
			for pname in b.node.parts:
				var body = b.node.parts[pname]
				if body != null and is_instance_valid(body):
					body.freeze = true
			b.node.process_mode = Node.PROCESS_MODE_DISABLED
		i -= 1

## Pause freezes the ragdolls mid-fall, like it freezes bullets in the air.
func set_paused(paused: bool) -> void:
	for b in bodies:
		if not is_instance_valid(b.node):
			continue
		# a body that already came to rest stays frozen through pause and resume
		var held: bool = paused or bool(b.get("settled", false))
		b.node.process_mode = Node.PROCESS_MODE_DISABLED if held else Node.PROCESS_MODE_INHERIT
		for pname in b.node.parts:
			var body = b.node.parts[pname]
			if body != null and is_instance_valid(body):
				body.freeze = held

func alive_bodies() -> int:
	var n := 0
	for b in bodies:
		if is_instance_valid(b.node):
			n += 1
	return n

func clear() -> void:
	while bodies.size() > 0:
		_drop(bodies.size() - 1)
	spawned = 0

func _drop(i: int) -> void:
	var b: Dictionary = bodies[i]
	bodies.remove_at(i)
	if is_instance_valid(b.node):
		b.node.queue_free()

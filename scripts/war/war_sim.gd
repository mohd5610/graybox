extends RefCounted
## Deterministic fixed-step battle simulation.
##
## Nothing in here touches the scene tree except read-only physics queries for
## line of sight, so the whole battle can be paused, sped up or slowed down by
## changing how often `step()` is called. Every timer, projectile and animation
## phase advances only inside `step()`, which is what makes pause freeze
## bullets mid-air and resume from exactly the same state.

signal fired(unit, muzzle: Vector3, dirs: Array, weapon: Dictionary)
signal bullet_hit(unit, part: String, point: Vector3, dir: Vector3, damage: float, lethal: bool)
signal wall_impact(point: Vector3, normal: Vector3)
signal unit_died(unit)
signal grenade_thrown(unit, from: Vector3, to: Vector3)
signal exploded(pos: Vector3, radius: float)

const Data = preload("res://scripts/war/war_data.gd")

const DT = 1.0 / 60.0
const EYE = 1.56
const CHEST = 1.22
const BODY_TOP = 1.82
const MAX_UNITS = 400
const MAX_CORPSES = 160
const CORPSE_LIFE = 18.0
const MAX_BULLETS = 900
const RETARGET_EVERY = 0.32
const CELL = 1.0
const INV_CELL = 1.0 / 1.0
const SIGHT = 46.0
## A soldier can step up this much without it counting as a wall, which is what
## makes the stepped ramp on the map walkable.
const STEP_UP = 0.42
const NAV_CELL = 1.0
const NAV_MIN = -21.5
const NAV_N = 43
const NEIGH_X = [0, 1, -1, 0, 0, 1, 1, -1, -1]
const NEIGH_Z = [0, 0, 0, 1, -1, 1, -1, 1, -1]

class Unit:
	var id = 0
	var team = "blue"
	var key = "ak47_soldier"
	var weapon: Dictionary = {}
	var pos = Vector3.ZERO
	var prev_pos = Vector3.ZERO
	var yaw = 0.0
	var prev_yaw = 0.0
	var hp = 100.0
	var max_hp = 100.0
	var order = "attack"
	var target = null
	var los = false
	var retarget_t = 0.0
	var fire_cd = 0.0
	var anim_t = 0.0
	var walk = 0.0
	var speed = 2.7
	var radius = 0.32
	var dead = false
	var death_t = 0.0
	var fall_dir = Vector3.FORWARD
	var hit_t = -10.0
	var hit_dir = Vector3.ZERO
	var selected = false
	var kills = 0
	var move_order = null
	var aim = 0.0            # smoothed facing error used by the view
	var avoid = Vector3.ZERO
	var avoid_t = 0.0
	var muzzle_t = 0.0
	var seed = 0.0
	var death_style = 0
	var corpse_slot = -1
	var ragdolled = false
	# --- wounds: damage that changes how a soldier fights
	var hits = 0                 # rounds that landed on this soldier
	var arm_hits = 0
	var leg_hits = 0
	var arm_hurt = 0.0           # 0..1: a wrecked arm (one-handed, wild aim)
	var leg_hurt = 0.0           # 0..1: a wrecked leg (slow, limping)
	var arm_side = "r"           # which arm took it
	var wounded = false          # hits >= 4 or badly hurt: fight from cover
	var crouch = 0.0             # view posture target, 0 standing .. 1 crouched
	var cover_pos = null         # where this soldier wants to hide
	var cover_peek = null        # where it leans out to shoot from the cover
	var cover_t = 0.0
	var peek_t = 0.0
	var peek_out = 0.0
	# --- weapon handling and squad behaviour
	var mag = 30                 # rounds in a full magazine
	var ammo = 30
	var reload_t = 0.0           # > 0 while reloading
	var reload_dur = 2.1
	var role = "assault"         # assault pushes, support fires from range
	var bound_t = 0.0            # time left in this leg of a bound
	var bound_move = true        # advancing or holding in overwatch
	var crawl = 0.0              # 0..1, a barely-alive soldier drags itself
	var no_see_t = 0.0           # how long since this soldier last saw an enemy
	var push = false             # stalemate breaker: advance until contact
	var push_stuck = 0.0         # time spent trying to push without moving
	var side_t = 0.0             # sidestep timer, used to walk around a wall
	var side_dir = Vector3.ZERO
	var hit_zone = ""            # last place a round landed, for hit reactions
	# --- ground and routing
	var vy = 0.0                 # vertical speed, so stepping off the deck is a fall
	var path: Array = []         # planned route around the map, in world points
	var path_i = 0               # which waypoint is next
	var path_goal = null         # the goal this route was planned for
	var path_t = 0.0             # cool-down before this soldier may plan again
	var stuck_t = 0.0            # how long it has wanted to move and not moved
	var best_goal = null         # goal the progress watch is measuring against
	var best_d = 0.0             # closest this soldier has come to that goal
	var no_prog_t = 0.0          # time since it last got closer
	var ground_y = 0.0           # cached ground height under this soldier
	# --- squad orders, suppression and grenades
	var hold_fire = false        # player order: keep the sights up, hold the trigger
	var focus_id = 0             # enemy the player pointed this soldier at
	var suppress = 0.0           # rounds cracking past, 0..3
	var suppressed = false       # enough of it to keep his head down
	var grenades = 1             # frags left in the pouch
	var throw_cd = 0.0           # cool-down before the next throw
	var throw_t = 0.0            # > 0 while the throw is being made

class Bullet:
	var pos = Vector3.ZERO
	var prev = Vector3.ZERO
	var vel = Vector3.ZERO
	var ttl = 0.0
	var damage = 0.0
	var team = "blue"
	var weapon_id = "ak47"
	var shooter = 0
	var alive = false
	var trail = 0.0

class Grenade:
	var pos = Vector3.ZERO
	var vel = Vector3.ZERO
	var fuse = 1.6
	var team = ""
	var damage = 118.0
	var shooter = 0
	var alive = false
	var spin = 0.0

var units: Array = []
var grenades_live: Array = []
var bullets: Array = []
var casualties = {"blue": 0, "red": 0}
var score = {"blue": 0, "red": 0}
var sim_time = 0.0
var running = false
var rng = RandomNumberGenerator.new()
## Axis-aligned solid boxes from the map. Collision, line of sight and bullet
## impacts are solved analytically against these, so the simulation is exact,
## deterministic and independent of the physics tick.
var boxes: Array = []
const WALK_OVER_H = 0.30
var _next_id = 1
var _suppress_budget := 22
var _free_bullets: Array = []
var _grid: Dictionary = {}
var _grid_cells: Array = []
var _corpses: Array = []
var _unit_by_id: Dictionary = {}
# cover searches are the only expensive part of wounds, so a few run per tick
var _cover_budget := 0
# route searches are rarer still: only soldiers that are actually blocked ask
var _path_budget := 0
var walk_boxes: Array = []
## Sloped walkable surfaces from the map: {x0,x1,z0,z1,h0,h1}. The ramp is one
## of these, so soldiers can walk up it instead of treating it as a wall.
var slopes: Array = []
var _sl := PackedFloat32Array()
var _sl_n := 0
# walkable surfaces flattened as x0,x1,z0,z1,top: the ground query runs for
# every soldier every tick, and packed floats are far cheaper than dictionaries
var _wb := PackedFloat32Array()
var _wb_n := 0
var _wb_min := Vector3.ZERO
var _wb_max := Vector3.ZERO
var _nav_h := PackedFloat32Array()
var _nav_ok := PackedByteArray()
var _nav_ready := false

func _init() -> void:
	rng.randomize()
	for i in MAX_BULLETS:
		var b = Bullet.new()
		bullets.append(b)
		_free_bullets.append(b)

# ---------------------------------------------------------------- spawning

func spawn(unit_key: String, team: String, order: String, at: Vector3, count: int) -> int:
	if team != "blue" and team != "red":
		return 0
	if not Data.UNITS.has(unit_key):
		return 0
	var made = 0
	var spread = 0.62
	for i in count:
		if units.size() >= MAX_UNITS:
			break
		var u = Unit.new()
		u.id = _next_id
		_next_id += 1
		u.key = unit_key
		var def: Dictionary = Data.UNITS[unit_key]
		u.team = team
		u.order = order if order in ["attack", "defend", "flank"] else "attack"
		u.hp = float(def.hp)
		u.max_hp = float(def.hp)
		u.speed = float(def.speed)
		u.radius = float(def.radius)
		u.weapon = Data.WEAPONS[def.weapon]
		u.seed = rng.randf() * 100.0
		u.mag = int(u.weapon.get("mag", 30))
		u.ammo = u.mag
		u.reload_dur = float(u.weapon.get("reload", 2.1))
		u.role = "support" if fmod(u.seed * 3.0, 3.0) > 2.0 else "assault"
		u.bound_t = 0.6 + fmod(u.seed * 5.0, 1.0) * 2.2
		# spiral placement so a 10x drop never stacks soldiers on one spot
		var ring = float(i) * 0.62
		var ang = float(i) * 2.399963 + rng.randf() * 0.4
		var off = Vector3(cos(ang) * ring, 0.0, sin(ang) * ring)
		u.pos = _free_spot(at + off, spread)
		u.prev_pos = u.pos
		u.yaw = rng.randf_range(-PI, PI)
		u.prev_yaw = u.yaw
		u.retarget_t = rng.randf() * RETARGET_EVERY
		units.append(u)
		_unit_by_id[u.id] = u
		made += 1
	if made > 0:
		running = true
	return made

## Nudge a spawn point out of walls and other soldiers.
func _free_spot(p: Vector3, radius: float) -> Vector3:
	_ensure_terrain()
	var out = _clamp_map(Vector3(p.x, p.y, p.z))
	out.y = ground_h(out.x, out.z, p.y)
	for attempt in 6:
		if _spot_is_clear(out, radius):
			return out
		var ang = float(attempt) * 1.7 + 0.5
		out = _clamp_map(out + Vector3(cos(ang), 0.0, sin(ang)) * 0.9)
		out.y = ground_h(out.x, out.z, p.y)
	return out

func _spot_is_clear(p: Vector3, radius: float) -> bool:
	if _solid(p, radius):
		return false
	for u in units:
		if u.dead:
			continue
		if Vector2(u.pos.x - p.x, u.pos.z - p.z).length() < radius * 1.35:
			return false
	return true

func _clamp_map(p: Vector3) -> Vector3:
	return Vector3(clampf(p.x, -20.9, 20.9), p.y, clampf(p.z, -20.9, 20.9))

# ---------------------------------------------------------------- terrain

## Build the walkable surface list and the navigation grid. Called lazily so a
## test that sets `boxes` by hand still gets terrain.
func _ensure_terrain() -> void:
	if _nav_ready:
		return
	_nav_ready = true
	walk_boxes.clear()
	for box in boxes:
		if box.get("walk", false):
			walk_boxes.append(box)
	_wb_min = Vector3(999.0, 0.0, 999.0)
	_wb_max = Vector3(-999.0, 0.0, -999.0)
	_sl.resize(maxi(1, slopes.size() * 6))
	_sl_n = 0
	for r in slopes:
		var so: int = _sl_n * 6
		_sl[so] = float(r.x0)
		_sl[so + 1] = float(r.x1)
		_sl[so + 2] = float(r.z0)
		_sl[so + 3] = float(r.z1)
		_sl[so + 4] = float(r.h0)
		_sl[so + 5] = float(r.h1)
		_wb_min.x = minf(_wb_min.x, _sl[so])
		_wb_min.z = minf(_wb_min.z, _sl[so + 2])
		_wb_max.x = maxf(_wb_max.x, _sl[so + 1])
		_wb_max.z = maxf(_wb_max.z, _sl[so + 3])
		_sl_n += 1
	_wb.resize(maxi(1, boxes.size() * 5))
	_wb_n = 0
	for box in boxes:
		if not box.get("walk", false):
			continue
		var lo: Vector3 = box.min
		var hi: Vector3 = box.max
		var o: int = _wb_n * 5
		_wb[o] = lo.x
		_wb[o + 1] = hi.x
		_wb[o + 2] = lo.z
		_wb[o + 3] = hi.z
		_wb[o + 4] = hi.y
		_wb_min.x = minf(_wb_min.x, lo.x)
		_wb_min.z = minf(_wb_min.z, lo.z)
		_wb_max.x = maxf(_wb_max.x, hi.x)
		_wb_max.z = maxf(_wb_max.z, hi.z)
		_wb_n += 1
	_nav_h.resize(NAV_N * NAV_N)
	_nav_ok.resize(NAV_N * NAV_N)
	for cz in NAV_N:
		for cx in NAV_N:
			var i: int = cz * NAV_N + cx
			var x: float = NAV_MIN + (float(cx) + 0.5) * NAV_CELL
			var z: float = NAV_MIN + (float(cz) + 0.5) * NAV_CELL
			var h: float = support_h(x, z)
			_nav_h[i] = h
			_nav_ok[i] = 0 if _solid(Vector3(x, h, z), 0.34) else 1

## Highest walkable surface at x,z, ignoring whether anyone could climb there.
func support_h(x: float, z: float) -> float:
	if (_wb_n == 0 and _sl_n == 0) or x < _wb_min.x or x > _wb_max.x or z < _wb_min.z or z > _wb_max.z:
		return 0.0
	var h := 0.0
	var i := 0
	var stop: int = _wb_n * 5
	while i < stop:
		if x >= _wb[i] and x <= _wb[i + 1] and z >= _wb[i + 2] and z <= _wb[i + 3]:
			var t: float = _wb[i + 4]
			if t > h:
				h = t
		i += 5
	var j := 0
	var sl_stop: int = _sl_n * 6
	while j < sl_stop:
		# a few centimetres of skin so a soldier standing right on the
		# seam of the ramp counts as on the ramp instead of flickering
		# between the slope and the floor
		if x >= _sl[j] - 0.06 and x <= _sl[j + 1] + 0.06 and z >= _sl[j + 2] - 0.06 and z <= _sl[j + 3] + 0.06:
			var span: float = maxf(0.0001, _sl[j + 1] - _sl[j])
			var st: float = clampf((x - _sl[j]) / span, 0.0, 1.0)
			var sh: float = lerpf(_sl[j + 4], _sl[j + 5], st)
			if sh > h:
				h = sh
		j += 6
	return h

## The ground a soldier at foot height `foot` is standing on: the highest
## walkable surface it could have stepped up onto.
func ground_h(x: float, z: float, foot: float = 0.0) -> float:
	if (_wb_n == 0 and _sl_n == 0) or x < _wb_min.x or x > _wb_max.x or z < _wb_min.z or z > _wb_max.z:
		return 0.0
	var reach: float = foot + STEP_UP + 0.02
	var h := 0.0
	var i := 0
	var stop: int = _wb_n * 5
	while i < stop:
		if x >= _wb[i] and x <= _wb[i + 1] and z >= _wb[i + 2] and z <= _wb[i + 3]:
			var t: float = _wb[i + 4]
			if t <= reach and t > h:
				h = t
		i += 5
	var j := 0
	var sl_stop: int = _sl_n * 6
	while j < sl_stop:
		# a few centimetres of skin so a soldier standing right on the
		# seam of the ramp counts as on the ramp instead of flickering
		# between the slope and the floor
		if x >= _sl[j] - 0.06 and x <= _sl[j + 1] + 0.06 and z >= _sl[j + 2] - 0.06 and z <= _sl[j + 3] + 0.06:
			var span: float = maxf(0.0001, _sl[j + 1] - _sl[j])
			var st: float = clampf((x - _sl[j]) / span, 0.0, 1.0)
			var sh: float = lerpf(_sl[j + 4], _sl[j + 5], st)
			if sh <= reach and sh > h:
				h = sh
		j += 6
	return h

# ---------------------------------------------------------------- stepping

func step(dt: float) -> void:
	_ensure_terrain()
	_cover_budget = 3
	_path_budget = 2
	_suppress_budget = 22
	sim_time += dt
	_rebuild_grid()
	for u in units:
		if u.dead:
			u.death_t += dt
			if u.death_t > CORPSE_LIFE and u.corpse_slot != -2:
				u.corpse_slot = -2
				_corpses.erase(u)
			continue
		_tick_unit(u, dt)
	_step_grenades(dt)
	_tick_bullets(dt)

func _tick_unit(u, dt: float) -> void:
	u.prev_pos = u.pos
	u.prev_yaw = u.yaw
	u.anim_t += dt
	u.fire_cd = maxf(0.0, u.fire_cd - dt)
	u.muzzle_t = maxf(0.0, u.muzzle_t - dt)
	u.retarget_t -= dt
	u.throw_cd = maxf(0.0, u.throw_cd - dt)
	u.throw_t = maxf(0.0, u.throw_t - dt)
	# suppression bleeds away once the fire slackens
	u.suppress = maxf(0.0, u.suppress - dt * 0.5)
	u.suppressed = u.suppress > 1.2
	if u.reload_t > 0.0:
		u.reload_t = maxf(0.0, u.reload_t - dt)
		if u.reload_t == 0.0:
			u.ammo = u.mag
	# a soldier at death's door stops walking and drags itself along
	var crawling: bool = u.hp <= u.max_hp * 0.22
	u.crawl = move_toward(u.crawl, 1.0 if crawling else 0.0, dt * 1.4)
	# Wounds that bad do not stop bleeding. A downed soldier bleeds out on its
	# own, so a battle cannot end with two dying men crawling at each other.
	if u.crawl > 0.6:
		u.hp -= 1.15 * dt
		if u.hp <= 0.0:
			_die(u, u.team, Vector3.ZERO, 0)
			return

	# --- target acquisition
	if u.retarget_t <= 0.0:
		u.retarget_t = RETARGET_EVERY * (0.85 + 0.3 * fmod(u.seed, 1.0))
		_acquire_target(u)
	if u.target != null and (u.target.dead or not is_instance_valid(u.target)):
		u.target = null
		u.los = false

	# --- movement goal
	var goal = null
	var want_speed = 1.0
	# Nobody sits in cover forever. A soldier that has gone several seconds
	# without a sight line on any enemy breaks cover and pushes to contact,
	# otherwise two dug-in squads would stare at each other all match.
	if u.target != null and u.los:
		u.no_see_t = 0.0
		u.push = false
	else:
		u.no_see_t += dt
		if u.no_see_t > 3.0:
			u.push = true
	if u.push and u.move_order == null and u.order != "defend":
		var pt = u.target
		if pt != null and not pt.dead:
			if u.side_t > 0.0:
				u.side_t -= dt
				goal = u.pos + u.side_dir * 2.5
			else:
				goal = pt.pos
			want_speed = 1.15 if not crawling else 1.0
			u.cover_pos = null
			u.cover_peek = null
		else:
			u.push = false
	elif u.wounded:
		# too hurt to keep advancing: get behind something and trade from cover
		goal = _cover_goal(u, dt)
		want_speed = 0.9
	elif u.move_order != null:
		goal = u.move_order
		if Vector2(u.pos.x - goal.x, u.pos.z - goal.z).length() < 0.75:
			u.move_order = null
			goal = null
	elif u.order == "attack":
		var t = u.target
		if t == null:
			t = _nearest_enemy_any(u)
		if t != null:
			var d = Vector2(u.pos.x - t.pos.x, u.pos.z - t.pos.z).length()
			# support hangs back and fires; assault closes
			var engage: float = float(u.weapon.range) * (0.74 if u.role == "support" else 0.52)
			if u.role == "support":
				engage = maxf(engage, 15.0)
			# bounding overwatch: alternate short rushes with a halt to shoot,
			# so a squad leapfrogs instead of walking into the guns together
			u.bound_t -= dt
			if u.bound_t <= 0.0:
				u.bound_move = not u.bound_move
				u.bound_t = (1.1 + fmod(u.seed * 11.0, 1.0) * 1.3) if u.bound_move else (1.4 + fmod(u.seed * 17.0, 1.0) * 1.6)
			if not u.bound_move and u.los and d < float(u.weapon.range) * 0.95:
				goal = null
			elif d > engage:
				# Each soldier aims at a slightly different point around the
				# target so a squad spreads into an arc instead of a single file.
				var ang: float = u.seed * 6.28318530718
				var ring: float = 0.9 + 2.2 * fmod(u.seed * 7.0, 1.0)
				goal = t.pos + Vector3(cos(ang) * ring, 0.0, sin(ang) * ring)
			elif u.los and d < 2.2:
				goal = u.pos + (u.pos - t.pos).normalized() * 2.0
	elif u.order == "flank":
		var t = u.target
		if t != null:
			var away = u.pos - t.pos
			away.y = 0.0
			if away.length() < 0.01:
				away = Vector3.FORWARD
			away = away.normalized()
			var side = Vector3(-away.z, 0.0, away.x)
			var side_sign = 1.0 if fmod(u.seed, 2.0) < 1.0 else -1.0
			goal = t.pos + away * (float(u.weapon.range) * 0.55) + side * (7.0 * side_sign)
			want_speed = 1.12

	# --- routing: if a route is already planned for this goal, walk it
	var wanted := false
	if goal != null:
		if u.path_goal != null and _flat_dist(goal, u.path_goal) > 2.5:
			u.path.clear()
			u.path_i = 0
			u.path_goal = null
		# a waypoint only counts as reached when it is at the soldier's own
		# height: two points can be a metre apart on the map and a storey apart
		# in the world, and skipping the climb is how a route falls apart
		while u.path_i < u.path.size():
			var wp: Vector3 = u.path[u.path_i]
			var near: float = 0.95 if u.path_i == u.path.size() - 1 else 0.48
			if _flat_dist(u.pos, wp) < near and absf(wp.y - u.pos.y) < 0.28:
				u.path_i += 1
			else:
				break
		if u.path_i >= u.path.size():
			u.path.clear()
			u.path_i = 0
			u.path_goal = null
		if not u.path.is_empty():
			goal = u.path[u.path_i]

	var moving = false
	var move_dir = Vector3.ZERO
	if goal != null:
		var delta: Vector3 = goal - u.pos
		delta.y = 0.0
		# a waypoint is a place to stand on, so close the last few centimetres
		# of it; a plain move order is fine to leave a step short
		var reach_ok: float = 0.06 if not u.path.is_empty() else 0.25
		if delta.length() > reach_ok:
			wanted = true
			move_dir = _steer(u, delta.normalized(), dt)
			moving = move_dir.length() > 0.01
	if moving:
		var hurt_speed: float = (1.0 - 0.45 * u.leg_hurt) * (0.82 if u.wounded else 1.0)
		hurt_speed *= 1.0 - 0.72 * u.crawl
		var step_len = u.speed * want_speed * hurt_speed * dt
		var next = u.pos + move_dir * step_len
		next = _slide(u, u.pos, next)
		u.pos = _clamp_map(next)
		u.walk = minf(1.0, u.walk + dt * 4.0)
	else:
		u.walk = maxf(0.0, u.walk - dt * 5.0)

	# --- ground: stand on the surface under the feet, fall off ledges. A soldier
	# that did not move this tick is already standing on the right surface.
	var gh: float = u.ground_y
	if moving or u.vy != 0.0 or absf(u.pos.y - gh) > 0.001:
		gh = ground_h(u.pos.x, u.pos.z, u.pos.y)
	u.ground_y = gh
	if u.pos.y > gh + 0.02:
		u.vy -= 22.0 * dt
		u.pos.y = maxf(gh, u.pos.y + u.vy * dt)
		if u.pos.y <= gh + 0.001:
			u.pos.y = gh
			u.vy = 0.0
	else:
		u.pos.y = gh
		u.vy = 0.0

	# --- blocked: a soldier that wants to move and makes no ground is walking
	# into a wall corner, so it plans a route around it instead of grinding
	if wanted:
		# Progress is measured against the best distance reached so far, not the
		# distance travelled this tick: a soldier sawing back and forth against
		# a wall has moved plenty and got nowhere at all.
		if u.best_goal == null or _flat_dist(goal, u.best_goal) > 1.5:
			u.best_goal = goal
			u.best_d = _flat_dist(goal, u.pos)
			u.no_prog_t = 0.0
		var d_now: float = _flat_dist(goal, u.pos)
		if d_now < u.best_d - 0.08:
			u.best_d = d_now
			u.no_prog_t = 0.0
		else:
			u.no_prog_t += dt
		u.stuck_t = u.no_prog_t
	else:
		u.stuck_t = 0.0
		u.no_prog_t = 0.0
		u.best_goal = null
	u.path_t = maxf(0.0, u.path_t - dt)
	# a soldier that stops making progress on a route has lost the route
	if u.no_prog_t > 1.2 and not u.path.is_empty():
		u.path.clear()
		u.path_i = 0
		u.path_goal = null
		u.stuck_t = 0.0
	if u.no_prog_t > 0.7 and u.path.is_empty() and u.path_t <= 0.0 and goal != null:
		u.path_t = 1.4
		if _path_budget > 0:
			_path_budget -= 1
			var route: Array = find_path(u.pos, goal)
			if route.size() > 1:
				u.path = route
				u.path_i = 1
				u.path_goal = goal
				u.stuck_t = 0.0

	# A push that makes no ground is walking into a wall. Sidestep along it for
	# a moment so the soldier works its way around instead of grinding in place.
	if u.push:
		var moved: float = Vector2(u.pos.x - u.prev_pos.x, u.pos.z - u.prev_pos.z).length()
		if moved < u.speed * dt * 0.35:
			u.push_stuck += dt
			if u.push_stuck > 0.9:
				u.push_stuck = 0.0
				var to_t := Vector3(0, 0, 1)
				if u.target != null:
					to_t = u.target.pos - u.pos
				to_t.y = 0.0
				if to_t.length() < 0.01:
					to_t = Vector3(0, 0, 1)
				to_t = to_t.normalized()
				var sgn: float = 1.0 if fmod(u.seed, 2.0) < 1.0 else -1.0
				u.side_dir = Vector3(-to_t.z, 0.0, to_t.x) * sgn
				u.side_t = 1.4
		else:
			u.push_stuck = 0.0

	# --- grenades: an enemy that has been out of sight behind cover for a
	# couple of seconds gets a frag lobbed over the wall
	var frag_target = u.target
	if u.grenades > 0 and u.throw_cd <= 0.0 and u.crawl < 0.2 and frag_target != null and not frag_target.dead:
		var gd: float = _flat_dist(u.pos, frag_target.pos)
		if gd > 6.0 and gd < 21.0 and u.no_see_t > 1.4 and not u.los:
			_throw_grenade(u, frag_target.pos)

	# --- posture: a badly hurt soldier fights low
	var want_crouch: float = 0.0
	if u.crawl > 0.2:
		want_crouch = 1.0
	elif u.wounded:
		want_crouch = 0.9
	elif u.suppressed:
		want_crouch = 0.8
	elif u.reload_t > 0.0:
		want_crouch = 0.55 if not moving else 0.3
	elif u.leg_hurt > 0.0 and not moving:
		want_crouch = 0.25 * u.leg_hurt
	u.crouch = lerpf(u.crouch, want_crouch, minf(1.0, dt * 4.0))

	# --- facing: the target wins, otherwise the walk direction
	var face = Vector3.ZERO
	var t = u.target
	if t != null and not t.dead:
		face = Vector3(t.pos.x - u.pos.x, 0.0, t.pos.z - u.pos.z)
	elif moving:
		face = move_dir
	if face.length() > 0.01:
		var want_yaw = atan2(-face.x, -face.z)
		var diff = wrapf(want_yaw - u.yaw, -PI, PI)
		var turn = clampf(diff, -9.0 * dt, 9.0 * dt)
		u.yaw = wrapf(u.yaw + turn, -PI, PI)
		u.aim = lerpf(u.aim, clampf(diff, -1.0, 1.0), minf(1.0, dt * 10.0))
	else:
		u.aim = lerpf(u.aim, 0.0, minf(1.0, dt * 6.0))

	# --- firing
	if t != null and not t.dead and u.fire_cd <= 0.0 and not u.hold_fire and u.throw_t <= 0.0:
		var to = Vector3(t.pos.x - u.pos.x, 0.0, t.pos.z - u.pos.z)
		var dist = to.length()
		var facing = absf(wrapf(atan2(-to.x, -to.z) - u.yaw, -PI, PI))
		if dist <= float(u.weapon.range) + 0.3 and facing < 0.26:
			var clear = u.los or _has_los(u, t)
			u.los = clear
			if clear:
				_shoot(u, t)

## Lob a frag so it lands on the target: solve the arc for a fixed flight time.
func _throw_grenade(u, at: Vector3) -> void:
	var g: Grenade = null
	for cand in grenades_live:
		if not cand.alive:
			g = cand
			break
	if g == null:
		g = Grenade.new()
		grenades_live.append(g)
	var from: Vector3 = u.pos + Vector3(0, 1.5, 0)
	var flat: Vector3 = Vector3(at.x - from.x, 0.0, at.z - from.z)
	var dist: float = clampf(flat.length(), 1.0, 30.0)
	var flight: float = clampf(dist * 0.075, 0.6, 1.5)
	var dir: Vector3 = flat.normalized() if flat.length() > 0.01 else Vector3.FORWARD
	# ballistic solve: horizontal speed to cover the distance, vertical speed to
	# come back down to the target's chest after `flight` seconds
	var vh: float = dist / flight
	var vy: float = (float(at.y + 0.4) - from.y + 0.5 * 26.0 * flight * flight) / flight
	g.pos = from
	g.vel = dir * vh + Vector3(0, vy, 0)
	g.fuse = flight + 0.35
	g.team = u.team
	g.shooter = u.id
	g.damage = 118.0
	g.spin = 0.0
	g.alive = true
	u.grenades -= 1
	u.throw_cd = 11.0
	u.throw_t = 0.45
	grenade_thrown.emit(u, from, at)

func _step_grenades(dt: float) -> void:
	for g in grenades_live:
		if not g.alive:
			continue
		g.vel.y -= 26.0 * dt
		g.pos += g.vel * dt
		g.spin += dt * 9.0
		g.fuse -= dt
		var ground: float = support_h(g.pos.x, g.pos.z)
		if g.fuse <= 0.0 or (g.pos.y <= ground + 0.08 and g.vel.y < 0.0):
			_explode(g)
			continue

func _explode(g: Grenade) -> void:
	g.alive = false
	var radius := 5.2
	var at: Vector3 = g.pos
	exploded.emit(at, radius)
	for u in units:
		if u.dead:
			continue
		var d: float = u.pos.distance_to(at)
		if d > radius:
			# still close enough to be rattled
			if d < radius * 2.0:
				u.suppress = minf(3.0, u.suppress + 1.1)
			continue
		var falloff: float = 1.0 - clampf(d / radius, 0.0, 1.0)
		var dmg: float = g.damage * (0.35 + 0.65 * falloff)
		u.suppress = minf(3.0, u.suppress + 2.0)
		if u.team == g.team:
			dmg *= 0.55
		u.hp -= dmg
		u.hit_t = sim_time
		u.hit_dir = (u.pos - at).normalized()
		_hurt(u, "torso", u.pos + Vector3(0, 1.1, 0), u.hit_dir, dmg)
		bullet_hit.emit(u, "torso", u.pos + Vector3(0, 1.1, 0), u.hit_dir, dmg, u.hp <= 0.0)
		if u.hp <= 0.0:
			_die(u, g.team, g.vel, g.shooter)

func _flat_dist(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()

func _steer(u, dir: Vector3, dt: float) -> Vector3:
	var out = dir
	# Separation from close neighbours. Dense crowds are the expensive case, so
	# this is a flat float kernel that stops after a few neighbours.
	var push_x = 0.0
	var push_z = 0.0
	var ux: float = u.pos.x
	var uz: float = u.pos.z
	var cell_x: int = floori(ux * INV_CELL)
	var cell_z: int = floori(uz * INV_CELL)
	# One metre cells: a soldier can only overlap someone in its own cell or one
	# of the eight around it (diagonal neighbours can meet at a corner).
	for n in 9:
		var bucket = _grid.get(Vector2i(cell_x + NEIGH_X[n], cell_z + NEIGH_Z[n]))
		if bucket == null:
			continue
		for other in bucket:
			if other == u:
				continue
			var dx: float = ux - other.pos.x
			var dz: float = uz - other.pos.z
			var want: float = (u.radius + other.radius) * 1.15
			var d2: float = dx * dx + dz * dz
			if d2 > want * want or d2 < 0.0004:
				continue
			var d: float = sqrt(d2)
			var k: float = (1.0 - d / want) / d
			push_x += dx * k
			push_z += dz * k
	if push_x != 0.0 or push_z != 0.0:
		out.x += push_x * 0.9
		out.z += push_z * 0.9

	# keep clear of walls and props with a short forward probe
	u.avoid_t -= dt
	if u.avoid_t <= 0.0:
		u.avoid_t = 0.15
		u.avoid = Vector3.ZERO
		var from: Vector3 = u.pos + Vector3(0, 0.85, 0)
		var probe: Dictionary = _segment_boxes(from, from + out.normalized() * 1.35, WALK_OVER_H)
		if not probe.is_empty():
			var n: Vector3 = probe.normal
			n.y = 0.0
			if n.length() > 0.01:
				u.avoid = n.normalized() * 1.6
	if u.avoid.length() > 0.01:
		out += u.avoid
	return out.normalized() if out.length() > 0.001 else Vector3.ZERO

## Move from `from` to `to`, sliding along anything in the way. Each axis is
## tried on its own so a soldier brushes past a wall instead of sticking.
func _slide(u, from: Vector3, to: Vector3) -> Vector3:
	var r: float = u.radius
	var p: Vector3 = from
	if not _solid(Vector3(to.x, from.y, from.z), r) and _can_step(from.y, to.x, from.z):
		p.x = to.x
	if not _solid(Vector3(p.x, from.y, to.z), r) and _can_step(from.y, p.x, to.z):
		p.z = to.z
	return Vector3(p.x, from.y, p.z)

## A surface more than a step above the feet is a face to walk around, not
## through. This is what stops soldiers climbing the deck's side wall while
## still letting them walk the ramp.
func _can_step(foot: float, x: float, z: float) -> bool:
	return support_h(x, z) <= foot + STEP_UP + 0.02

## True when a standing soldier centred here, with its feet at p.y, would be
## inside a solid prop. Steps within reach are not walls, and a prop that
## starts above the soldier's head is something to walk under.
func _solid(p: Vector3, r: float) -> bool:
	for box in boxes:
		var lo: Vector3 = box.min
		var hi: Vector3 = box.max
		if hi.y <= p.y + WALK_OVER_H:
			continue
		if lo.y > p.y + BODY_TOP:
			continue
		if hi.y <= p.y + STEP_UP and box.get("walk", false):
			continue
		if p.x > lo.x - r and p.x < hi.x + r and p.z > lo.z - r and p.z < hi.z + r:
			return true
	return false

## Nearest solid box along a segment, as {t, point, normal}, or {} when clear.
## `min_height` skips props low enough for a walking soldier to ignore.
func _segment_boxes(from: Vector3, to: Vector3, min_height = -1.0, climb = -1.0) -> Dictionary:
	var best := {}
	var best_t: float = 2.0
	var d: Vector3 = to - from
	for box in boxes:
		var lo: Vector3 = box.min
		var hi: Vector3 = box.max
		if min_height > 0.0 and hi.y <= min_height:
			continue
		if climb >= 0.0 and hi.y <= climb + STEP_UP and box.get("walk", false):
			continue
		var tmin: float = 0.0
		var tmax: float = 1.0
		var axis: int = 0
		var sign_axis: float = 1.0
		var ok: bool = true
		for a in 3:
			var fa: float = from[a]
			var da: float = d[a]
			var mn: float = lo[a]
			var mx: float = hi[a]
			if absf(da) < 0.000001:
				if fa < mn or fa > mx:
					ok = false
					break
				continue
			var t1: float = (mn - fa) / da
			var t2: float = (mx - fa) / da
			var sg: float = -1.0
			if t1 > t2:
				var tmp: float = t1
				t1 = t2
				t2 = tmp
				sg = 1.0
			if t1 > tmin:
				tmin = t1
				axis = a
				sign_axis = sg
			tmax = minf(tmax, t2)
			if tmin > tmax:
				ok = false
				break
		if ok and tmin < best_t:
			best_t = tmin
			var n := Vector3.ZERO
			n[axis] = sign_axis
			best = {"t": tmin, "point": from + d * tmin, "normal": n}
	return best

func _acquire_target(u) -> void:
	# a soldier told to hunt a particular enemy looks for him first, even if
	# somebody else is closer
	if u.focus_id != 0:
		for other in units:
			if other.id == u.focus_id:
				if not other.dead and other.team != u.team:
					var fd: float = Vector2(u.pos.x - other.pos.x, u.pos.z - other.pos.z).length()
					if fd < SIGHT * 1.6:
						u.target = other
						u.los = _has_los(u, other)
						return
				break
		u.focus_id = 0
	var best = null
	var best_d = SIGHT
	for other in units:
		if other.dead or other.team == u.team:
			continue
		var d = u.pos.distance_squared_to(other.pos)
		if d < best_d * best_d:
			best_d = sqrt(d)
			best = other
	if best == null:
		if u.target != null and not u.target.dead and Vector2(u.pos.x - u.target.pos.x, u.pos.z - u.target.pos.z).length() < SIGHT * 1.4:
			u.los = _has_los(u, u.target)
			return
		u.target = null
		u.los = false
		return
	u.target = best
	u.los = _has_los(u, best)

func _nearest_enemy_any(u):
	var best = null
	var best_d = INF
	for other in units:
		if other.dead or other.team == u.team:
			continue
		var d = u.pos.distance_squared_to(other.pos)
		if d < best_d:
			best_d = d
			best = other
	return best

func _has_los(a, b) -> bool:
	return _los_points(a.pos + Vector3(0, EYE, 0), b.pos + Vector3(0, CHEST, 0))

## Line of sight between two world points.
func _los_points(from: Vector3, to: Vector3) -> bool:
	return _segment_boxes(from, to).is_empty()

# ---------------------------------------------------------------- shooting

func _shoot(u, target) -> void:
	var w: Dictionary = u.weapon
	# empty magazine: reload before the next round, which costs time and a
	# couple of seconds of silence
	if u.reload_t > 0.0:
		return
	if u.ammo <= 0:
		u.reload_t = u.reload_dur
		return
	u.ammo -= 1
	# a wrecked arm is slow on the trigger and cannot hold the rifle steady
	u.fire_cd = 60.0 / float(w.rpm) * (1.0 + 0.9 * u.arm_hurt)
	u.muzzle_t = 0.055
	var fwd = Vector3(-sin(u.yaw), 0.0, -cos(u.yaw))
	var muzzle_pos: Vector3 = u.pos + fwd * float(w.muzzle) + Vector3(0, 1.32, 0)
	var aim_at: Vector3 = target.pos + Vector3(0, CHEST - 0.1, 0)
	var base: Vector3 = (aim_at - muzzle_pos).normalized()
	var travel: float = muzzle_pos.distance_to(aim_at)
	var rf: float = clampf(travel / maxf(1.0, float(w.range)), 0.0, 1.0)
	var spread_deg: float = float(w.spread) + float(w.move_spread) * u.walk + float(w.get("range_spread", 0.0)) * rf * rf
	# wounds, crouching and pain all cost accuracy
	spread_deg += u.arm_hurt * 2.6 + u.leg_hurt * 0.5
	if u.wounded:
		spread_deg += 0.9
	spread_deg += u.crawl * 3.5
	# a soldier with rounds snapping past his ears does not shoot straight
	spread_deg += u.suppress * 1.6
	if u.crouch > 0.5:
		spread_deg *= 0.85
	var pellets = int(w.pellets)
	var dirs: Array = []
	for i in pellets:
		var dir = _spread_dir(base, deg_to_rad(spread_deg))
		dirs.append(dir)
		_spawn_bullet(muzzle_pos, dir, w, u)
	fired.emit(u, muzzle_pos, dirs, w)

func _spread_dir(dir: Vector3, angle: float) -> Vector3:
	if angle <= 0.0001:
		return dir
	# random point inside the cone, uniform in solid angle
	var up = Vector3.UP if absf(dir.y) < 0.95 else Vector3.RIGHT
	var right = dir.cross(up).normalized()
	var up2 = right.cross(dir).normalized()
	var r = angle * sqrt(rng.randf())
	var phi = rng.randf() * TAU
	return (dir * cos(r) + (right * cos(phi) + up2 * sin(phi)) * sin(r)).normalized()

func _spawn_bullet(from: Vector3, dir: Vector3, w: Dictionary, u) -> void:
	if _free_bullets.is_empty():
		return
	var b: Bullet = _free_bullets.pop_back()
	b.pos = from
	b.prev = from
	b.vel = dir * float(w.speed)
	b.ttl = clampf(float(w.range) / float(w.speed) * 1.6 + 0.25, 0.3, 1.6)
	b.damage = float(w.damage)
	b.team = u.team if u != null else ""
	b.weapon_id = u.key if u != null else ""
	b.shooter = u.id if u != null else 0
	b.alive = true

func _tick_bullets(dt: float) -> void:
	for b in bullets:
		if not b.alive:
			continue
		b.prev = b.pos
		b.pos += b.vel * dt
		b.ttl -= dt
		var wall = _segment_boxes(b.prev, b.pos)
		var wall_t = 1.0
		if not wall.is_empty():
			wall_t = float(wall.t)
		var hit_unit = null
		var hit_t = 2.0
		var lo_x: float = minf(b.prev.x, b.pos.x) - 1.0
		var hi_x: float = maxf(b.prev.x, b.pos.x) + 1.0
		var lo_z: float = minf(b.prev.z, b.pos.z) - 1.0
		var hi_z: float = maxf(b.prev.z, b.pos.z) + 1.0
		# only scan the grid cells the bullet passed through
		var cx0: int = floori(lo_x * INV_CELL)
		var cx1: int = floori(hi_x * INV_CELL)
		var cz0: int = floori(lo_z * INV_CELL)
		var cz1: int = floori(hi_z * INV_CELL)
		for gx in range(cx0, cx1 + 1):
			for gz in range(cz0, cz1 + 1):
				var bucket = _grid.get(Vector2i(gx, gz))
				if bucket == null:
					continue
				for u in bucket:
					if u.dead or u.team == b.team or u.id == b.shooter:
						continue
					if u.pos.x < lo_x or u.pos.x > hi_x or u.pos.z < lo_z or u.pos.z > hi_z:
						continue
					var t = _segment_body_hit(b.prev, b.pos, u)
					if t >= 0.0 and t < hit_t:
						hit_t = t
						hit_unit = u
		if hit_unit != null and hit_t <= wall_t:
			var point: Vector3 = b.prev.lerp(b.pos, hit_t)
			var y: float = point.y - hit_unit.pos.y
			var zone = "torso"
			var mult = 1.0
			var lateral: float = (point.x - hit_unit.pos.x) * cos(hit_unit.yaw) - (point.z - hit_unit.pos.z) * sin(hit_unit.yaw)
			if y > 1.52:
				zone = "head"
				mult = 2.6
			elif y < 0.92:
				zone = "legs"
				mult = 0.72
			elif absf(lateral) > 0.21:
				# a side-on round takes the arm instead of the chest
				zone = "arm"
				mult = 0.6
			var dmg: float = b.damage * mult
			hit_unit.hp -= dmg
			hit_unit.suppress = minf(3.0, hit_unit.suppress + 0.8)
			hit_unit.hit_t = sim_time
			hit_unit.hit_dir = b.vel.normalized()
			_hurt(hit_unit, zone, point, b.vel, dmg)
			var lethal = hit_unit.hp <= 0.0
			bullet_hit.emit(hit_unit, zone, point, b.vel.normalized(), dmg, lethal)
			_kill_bullet(b)
			if lethal:
				_die(hit_unit, b.team, b.vel, b.shooter)
			continue
		if not wall.is_empty():
			# a round slapping the wall next to a soldier is what pins him
			_suppress_near(wall.point, 3.6, 0.55, b.shooter)
			wall_impact.emit(wall.point, wall.normal)
			_kill_bullet(b)
			continue
		if b.ttl <= 0.0:
			_kill_bullet(b)

## Rattle every soldier standing near a point: used for rounds striking cover
## and for blast, so suppression follows the fighting rather than the bullet
## list, which keeps it cheap with a thousand rounds in the air.
func _suppress_near(at: Vector3, radius: float, amount: float, except_id := 0) -> void:
	if _suppress_budget <= 0:
		return
	_suppress_budget -= 1
	var cx: int = floori(at.x * INV_CELL)
	var cz: int = floori(at.z * INV_CELL)
	var r2: float = radius * radius
	for n in 9:
		var cell := Vector2i(cx + NEIGH_X[n], cz + NEIGH_Z[n])
		var bucket = _grid.get(cell)
		if bucket == null:
			continue
		for u in bucket:
			if u.dead or u.id == except_id:
				continue
			if u.pos.distance_squared_to(at) < r2:
				u.suppress = minf(3.0, u.suppress + amount)

## Wounds that change how a soldier fights. An arm hit trades accuracy and
## rate of fire; a leg hit costs speed and eventually the ability to stand;
## four hits or a badly hurt body forces the soldier to fight from cover.
func _hurt(u, zone: String, point: Vector3, vel: Vector3, _dmg: float) -> void:
	u.hits += 1
	u.hit_zone = zone
	match zone:
		"arm":
			u.arm_hits += 1
			u.arm_hurt = minf(1.0, u.arm_hurt + 0.6)
			var lateral: float = (point.x - u.pos.x) * cos(u.yaw) - (point.z - u.pos.z) * sin(u.yaw)
			u.arm_side = "r" if lateral > 0.0 else "l"
		"legs":
			u.leg_hits += 1
			u.leg_hurt = minf(1.0, u.leg_hurt + 0.55)
	if not u.wounded and (u.hits >= 4 or u.hp <= u.max_hp * 0.35 or u.leg_hits >= 2):
		u.wounded = true
		u.cover_pos = null
		u.cover_peek = null
		u.cover_t = 0.0

## Somewhere to hide from `threat` within `reach`: a spot on the far side of a
## solid box that breaks line of sight, plus a spot beside it to lean out of.
func _find_cover(from: Vector3, threat: Vector3, reach: float) -> Dictionary:
	var best := {}
	var best_d: float = reach
	var eye_target: Vector3 = threat + Vector3(0, CHEST, 0)
	for box in boxes:
		if box.max.y < 1.15:
			continue                      # too low to hide behind
		var center := Vector3((box.min.x + box.max.x) * 0.5, 0.0, (box.min.z + box.max.z) * 0.5)
		var flat := Vector2(center.x - from.x, center.z - from.z).length()
		if flat > reach + 7.0:
			continue
		var away := Vector3(center.x - threat.x, 0.0, center.z - threat.z)
		if away.length() < 0.01:
			continue
		away = away.normalized()
		var ext: float = absf(away.x) * (box.max.x - box.min.x) * 0.5 + absf(away.z) * (box.max.z - box.min.z) * 0.5
		var hide := Vector3(center.x, 0.0, center.z) + away * (ext + 0.62)
		hide = _clamp_map(hide)
		if _solid(hide, 0.45):
			continue
		if _los_points(hide + Vector3(0, 1.0, 0), eye_target):
			continue                      # not actually hidden
		var d: float = from.distance_to(hide)
		if d >= best_d:
			continue
		var tangent := Vector3(-away.z, 0.0, away.x)
		var peek: Vector3 = hide + tangent * 1.35
		if _solid(peek, 0.45) or _los_points(peek + Vector3(0, 1.0, 0), eye_target):
			peek = hide - tangent * 1.35
			if _solid(peek, 0.45):
				peek = hide
		best_d = d
		best = {"pos": hide, "peek": peek}
	return best

## Where a wounded soldier should be walking this tick: to cover, then lean out
## and back in to trade shots.
func _cover_goal(u, dt: float) -> Variant:
	if u.cover_pos == null:
		u.cover_t -= dt
		if u.cover_t > 0.0:
			return null
		u.cover_t = 3.0
		if _cover_budget <= 0:
			u.cover_t = 0.2
			return null
		_cover_budget -= 1
		var threat = u.target
		if threat == null:
			threat = _nearest_enemy_any(u)
		if threat == null:
			return null
		var c: Dictionary = _find_cover(u.pos, threat.pos, 15.0)
		if c.is_empty():
			return null
		u.cover_pos = c.pos
		u.cover_peek = c.peek
		u.peek_t = 0.0
		u.peek_out = 0.0
	var hide: Vector3 = u.cover_pos
	if Vector2(u.pos.x - hide.x, u.pos.z - hide.z).length() > 0.9:
		return hide
	# at cover: hide, then lean out to shoot when nothing can be hit from here
	if u.target != null and u.los:
		u.peek_t = randf_range(1.2, 2.4)
		return null
	u.peek_t -= dt
	if u.peek_t <= 0.0:
		u.peek_t = randf_range(1.5, 2.8)
		u.peek_out = 0.0 if u.peek_out > 0.0 else 1.0
	if u.peek_out > 0.0 and u.cover_peek != null:
		var p: Vector3 = u.cover_peek
		if Vector2(u.pos.x - p.x, u.pos.z - p.z).length() > 0.5:
			return p
	return null

func _kill_bullet(b) -> void:
	b.alive = false
	_free_bullets.append(b)

## Closest point where segment a->b enters the unit's body capsule, or -1.
func _segment_body_hit(a: Vector3, b: Vector3, u) -> float:
	var r: float = u.radius * 1.02 + 0.06
	var ax = a.x - u.pos.x
	var az = a.z - u.pos.z
	var dx = b.x - a.x
	var dz = b.z - a.z
	var da = dx * dx + dz * dz
	if da < 0.000001:
		return -1.0
	var db = 2.0 * (ax * dx + az * dz)
	var dc = ax * ax + az * az - r * r
	var disc = db * db - 4.0 * da * dc
	if disc < 0.0:
		return -1.0
	var sq = sqrt(disc)
	var t1 = (-db - sq) / (2.0 * da)
	var t2 = (-db + sq) / (2.0 * da)
	var t = t1
	if t < 0.0:
		if t2 < 0.0:
			return -1.0
		t = 0.0
	if t > 1.0:
		return -1.0
	# vertical extent: a soldier, not an infinite pillar
	var y: float = a.y + (b.y - a.y) * t
	var base_y: float = u.pos.y
	if y < base_y + 0.12 or y > base_y + BODY_TOP:
		return -1.0
	return t

func _die(u, killer_team: String, dir: Vector3, killer_id = 0) -> void:
	if u.dead:
		return
	u.dead = true
	u.death_t = 0.0
	u.hp = 0.0
	u.selected = false
	u.move_order = null
	u.walk = 0.0
	u.fall_dir = Vector3(dir.x, 0.0, dir.z).normalized()
	if u.fall_dir.length() < 0.01:
		u.fall_dir = Vector3.FORWARD
	u.death_style = rng.randi() % 3
	casualties[u.team] = int(casualties[u.team]) + 1
	if killer_team != u.team:
		score[killer_team] = int(score[killer_team]) + 1
	var killer = _unit_by_id.get(killer_id)
	if killer != null and not killer.dead:
		killer.kills += 1
	_corpses.append(u)
	while _corpses.size() > MAX_CORPSES:
		var old = _corpses.pop_front()
		old.corpse_slot = -2
	unit_died.emit(u)

# ---------------------------------------------------------------- queries

# ---------------------------------------------------------------- routing

func _nav_cell_of(p: Vector3) -> Vector2i:
	return Vector2i(
		clampi(floori((p.x - NAV_MIN) / NAV_CELL), 0, NAV_N - 1),
		clampi(floori((p.z - NAV_MIN) / NAV_CELL), 0, NAV_N - 1))

func _nav_centre(c: Vector2i) -> Vector3:
	var i: int = c.y * NAV_N + c.x
	return Vector3(NAV_MIN + (float(c.x) + 0.5) * NAV_CELL, _nav_h[i], NAV_MIN + (float(c.y) + 0.5) * NAV_CELL)

## Nearest walkable cell to `c`, searched in rings so a point inside a prop
## still gets a route instead of giving up.
func _nav_nearest(c: Vector2i) -> Vector2i:
	if _nav_ok[c.y * NAV_N + c.x] == 1:
		return c
	for r in range(1, 4):
		var best := Vector2i(-1, -1)
		var best_d := 999.0
		for dz in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if absi(dx) != r and absi(dz) != r:
					continue
				var nx: int = c.x + dx
				var nz: int = c.y + dz
				if nx < 0 or nz < 0 or nx >= NAV_N or nz >= NAV_N:
					continue
				if _nav_ok[nz * NAV_N + nx] == 0:
					continue
				var d: float = float(dx * dx + dz * dz)
				if d < best_d:
					best_d = d
					best = Vector2i(nx, nz)
		if best.x >= 0:
			return best
	return Vector2i(-1, -1)

## Nearest walkable cell that is at about the height the soldier is standing at.
## A cell whose surface is a storey above its feet is the middle of a ramp, not
## a place to start a route from.
func _nav_nearest_at(c: Vector2i, foot: float) -> Vector2i:
	for r in range(0, 5):
		var best := Vector2i(-1, -1)
		var best_d := 999.0
		for dz in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if r > 0 and absi(dx) != r and absi(dz) != r:
					continue
				var nx: int = c.x + dx
				var nz: int = c.y + dz
				if nx < 0 or nz < 0 or nx >= NAV_N or nz >= NAV_N:
					continue
				var ni: int = nz * NAV_N + nx
				if _nav_ok[ni] == 0:
					continue
				if absf(_nav_h[ni] - foot) > STEP_UP + 0.05:
					continue
				var d: float = float(dx * dx + dz * dz)
				if d < best_d:
					best_d = d
					best = Vector2i(nx, nz)
		if best.x >= 0:
			return best
	return _nav_nearest(c)

## True when a soldier could walk the straight line between two points, with the
## height allowed to change gently along the way. Used to skip a route that is
## no better than walking straight at the goal.
func nav_clear(a: Vector3, b: Vector3) -> bool:
	var d: Vector3 = b - a
	d.y = 0.0
	var len: float = d.length()
	if len < 0.01:
		return true
	var steps: int = maxi(1, int(ceil(len / 0.7)))
	# height is measured as the surface underfoot, so a route that would have to
	# climb a wall or drop off a ledge is rejected here
	var prev_h: float = a.y
	for i in range(1, steps + 1):
		var t: float = float(i) / float(steps)
		var x: float = a.x + d.x * t
		var z: float = a.z + d.z * t
		var h: float = support_h(x, z)
		if absf(h - prev_h) > STEP_UP + 0.02:
			return false
		if _solid(Vector3(x, h, z), 0.3):
			return false
		prev_h = h
	return true

const NAV_DX = [1, -1, 0, 0, 1, 1, -1, -1]
const NAV_DZ = [0, 0, 1, -1, 1, -1, 1, -1]

## A* over the navigation grid. Returns world-space waypoints from just after
## `from` up to `to`, or an empty array when no route is needed or found.
func find_path(from: Vector3, to: Vector3) -> Array:
	var out: Array = []
	_ensure_terrain()
	if nav_clear(from, to):
		return out
	var a: Vector2i = _nav_nearest_at(_nav_cell_of(from), from.y)
	var b: Vector2i = _nav_nearest(_nav_cell_of(to))
	if a.x < 0 or b.x < 0:
		return out
	var n: int = NAV_N * NAV_N
	var start: int = a.y * NAV_N + a.x
	var goal: int = b.y * NAV_N + b.x
	if start == goal:
		return out
	var g := PackedFloat32Array()
	g.resize(n)
	g.fill(INF)
	var f := PackedFloat32Array()
	f.resize(n)
	f.fill(INF)
	var came := PackedInt32Array()
	came.resize(n)
	came.fill(-1)
	var closed := PackedByteArray()
	closed.resize(n)
	var open: Array = [start]
	g[start] = 0.0
	f[start] = _nav_h_cost(a, b)
	var best_node := start
	var best_h := f[start]
	var guard := 0
	while not open.is_empty() and guard < 1400:
		guard += 1
		# pop the lowest f
		var bi := 0
		var bf: float = f[open[0]]
		for i in range(1, open.size()):
			var fi: float = f[open[i]]
			if fi < bf:
				bf = fi
				bi = i
		var cur: int = open[bi]
		open.remove_at(bi)
		if cur == goal:
			break
		if closed[cur] == 1:
			continue
		closed[cur] = 1
		if bf < best_h:
			best_h = bf
			best_node = cur
		var cx: int = cur % NAV_N
		var cz: int = cur / NAV_N
		var hc: float = _nav_h[cur]
		for k in 8:
			var nx: int = cx + NAV_DX[k]
			var nz: int = cz + NAV_DZ[k]
			if nx < 0 or nz < 0 or nx >= NAV_N or nz >= NAV_N:
				continue
			var ni: int = nz * NAV_N + nx
			if _nav_ok[ni] == 0 or closed[ni] == 1:
				continue
			if absf(_nav_h[ni] - hc) > STEP_UP + 0.02:
				continue
			if k >= 4:
				# no cutting a corner between two solid cells
				if _nav_ok[cz * NAV_N + nx] == 0 or _nav_ok[nz * NAV_N + cx] == 0:
					continue
			var step: float = NAV_CELL if k < 4 else NAV_CELL * 1.4142
			var ng: float = g[cur] + step
			if ng >= g[ni]:
				continue
			g[ni] = ng
			f[ni] = ng + _nav_h_cost(Vector2i(nx, nz), b)
			came[ni] = cur
			open.append(ni)
	# reconstruct, prefer the goal, else the closest cell we reached
	var end: int = goal if came[goal] >= 0 else best_node
	if end == start:
		return out
	var chain: Array = []
	var node: int = end
	var safety := 0
	while node != start and node >= 0 and safety < n:
		safety += 1
		chain.push_front(node)
		node = came[node]
	for idx in chain:
		out.append(_nav_centre(Vector2i(idx % NAV_N, idx / NAV_N)))
	out.append(Vector3(to.x, support_h(to.x, to.z), to.z))
	return out

func _nav_h_cost(a: Vector2i, b: Vector2i) -> float:
	var dx: int = absi(a.x - b.x)
	var dz: int = absi(a.y - b.y)
	var lo: int = mini(dx, dz)
	return (float(dx + dz) + (1.4142 - 2.0) * float(lo)) * NAV_CELL

func _rebuild_grid() -> void:
	for cell in _grid_cells:
		_grid[cell].clear()
	for u in units:
		if u.dead:
			continue
		var cell = Vector2i(floori(u.pos.x * INV_CELL), floori(u.pos.z * INV_CELL))
		var bucket = _grid.get(cell)
		if bucket == null:
			bucket = []
			_grid[cell] = bucket
			_grid_cells.append(cell)
		bucket.append(u)

func alive_count(team = "") -> int:
	var n = 0
	for u in units:
		if u.dead:
			continue
		if team == "" or u.team == team:
			n += 1
	return n

func unit_at_point(p: Vector3, max_dist = 1.1):
	var best = null
	var best_d = max_dist
	for u in units:
		if u.dead:
			continue
		var d: float = Vector2(u.pos.x - p.x, u.pos.z - p.z).length()
		if d < best_d:
			best_d = d
			best = u
	return best

func set_order(unit, order: String) -> void:
	if unit == null:
		return
	if order in ["attack", "defend", "flank"]:
		unit.order = order
		unit.move_order = null

func remove_unit(u) -> void:
	if u == null:
		return
	u.dead = true
	u.corpse_slot = -2
	units.erase(u)
	_unit_by_id.erase(u.id)
	if u in _corpses:
		_corpses.erase(u)

func clear() -> void:
	units.clear()
	_unit_by_id.clear()
	_corpses.clear()
	# Grenades belong to the battle they were thrown in. A live fuse left in
	# the list would keep ticking after a clear() and explode into the empty
	# (or restarted) simulation, so they are all retired here.
	for g in grenades_live:
		g.alive = false
	grenades_live.clear()
	casualties = {"blue": 0, "red": 0}
	score = {"blue": 0, "red": 0}
	sim_time = 0.0
	running = false
	# The spatial grid is rebuilt every step, but it still holds references to
	# the units that just left, so drop those now instead of waiting for a step.
	for cell in _grid_cells:
		var bucket = _grid.get(cell)
		if bucket != null:
			bucket.clear()
	_grid.clear()
	_grid_cells.clear()
	for b in bullets:
		b.alive = false
	_free_bullets.clear()
	for b in bullets:
		_free_bullets.append(b)

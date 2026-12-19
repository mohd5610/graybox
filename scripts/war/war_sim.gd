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
const NEIGH_X = [0, 1, -1, 0, 0]
const NEIGH_Z = [0, 0, 0, 1, -1]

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

var units: Array = []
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
var _free_bullets: Array = []
var _grid: Dictionary = {}
var _grid_cells: Array = []
var _corpses: Array = []
var _unit_by_id: Dictionary = {}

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
	var out = Vector3(p.x, 0.0, p.z)
	out = _clamp_map(out)
	for attempt in 6:
		if _spot_is_clear(out, radius):
			return out
		var ang = float(attempt) * 1.7 + 0.5
		out = _clamp_map(out + Vector3(cos(ang), 0.0, sin(ang)) * 0.9)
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
	return Vector3(clampf(p.x, -20.9, 20.9), 0.0, clampf(p.z, -20.9, 20.9))

# ---------------------------------------------------------------- stepping

func step(dt: float) -> void:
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
	_tick_bullets(dt)

func _tick_unit(u, dt: float) -> void:
	u.prev_pos = u.pos
	u.prev_yaw = u.yaw
	u.anim_t += dt
	u.fire_cd = maxf(0.0, u.fire_cd - dt)
	u.muzzle_t = maxf(0.0, u.muzzle_t - dt)
	u.retarget_t -= dt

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
	if u.move_order != null:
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
			var engage = float(u.weapon.range) * 0.62
			if d > engage:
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

	var moving = false
	var move_dir = Vector3.ZERO
	if goal != null:
		var delta: Vector3 = goal - u.pos
		delta.y = 0.0
		if delta.length() > 0.6:
			move_dir = _steer(u, delta.normalized(), dt)
			moving = move_dir.length() > 0.01
	if moving:
		var step_len = u.speed * want_speed * dt
		var next = u.pos + move_dir * step_len
		next = _slide(u, u.pos, next)
		u.pos = _clamp_map(next)
		u.walk = minf(1.0, u.walk + dt * 4.0)
	else:
		u.walk = maxf(0.0, u.walk - dt * 5.0)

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
	if t != null and not t.dead and u.fire_cd <= 0.0:
		var to = Vector3(t.pos.x - u.pos.x, 0.0, t.pos.z - u.pos.z)
		var dist = to.length()
		var facing = absf(wrapf(atan2(-to.x, -to.z) - u.yaw, -PI, PI))
		if dist <= float(u.weapon.range) + 0.3 and facing < 0.26:
			var clear = u.los or _has_los(u, t)
			u.los = clear
			if clear:
				_shoot(u, t)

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
	# One metre cells: a soldier can only overlap someone in its own cell or the
	# four cells directly beside it, so five lookups cover every possible pair.
	for n in 5:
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
		u.avoid_t = 0.12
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
	if not _solid(Vector3(to.x, 0.0, from.z), r):
		p.x = to.x
	if not _solid(Vector3(p.x, 0.0, to.z), r):
		p.z = to.z
	return Vector3(p.x, 0.0, p.z)

## True when a standing soldier centred here would be inside a solid prop.
func _solid(p: Vector3, r: float) -> bool:
	for box in boxes:
		var lo: Vector3 = box.min
		var hi: Vector3 = box.max
		if hi.y <= WALK_OVER_H:
			continue
		if p.x > lo.x - r and p.x < hi.x + r and p.z > lo.z - r and p.z < hi.z + r:
			return true
	return false

## Nearest solid box along a segment, as {t, point, normal}, or {} when clear.
## `min_height` skips props low enough for a walking soldier to ignore.
func _segment_boxes(from: Vector3, to: Vector3, min_height = -1.0) -> Dictionary:
	var best := {}
	var best_t: float = 2.0
	var d: Vector3 = to - from
	for box in boxes:
		var lo: Vector3 = box.min
		var hi: Vector3 = box.max
		if min_height > 0.0 and hi.y <= min_height:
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
	u.fire_cd = 60.0 / float(w.rpm)
	u.muzzle_t = 0.055
	var fwd = Vector3(-sin(u.yaw), 0.0, -cos(u.yaw))
	var muzzle_pos: Vector3 = u.pos + fwd * float(w.muzzle) + Vector3(0, 1.32, 0)
	var aim_at: Vector3 = target.pos + Vector3(0, CHEST - 0.1, 0)
	var base: Vector3 = (aim_at - muzzle_pos).normalized()
	var travel: float = muzzle_pos.distance_to(aim_at)
	var rf: float = clampf(travel / maxf(1.0, float(w.range)), 0.0, 1.0)
	var spread_deg: float = float(w.spread) + float(w.move_spread) * u.walk + float(w.get("range_spread", 0.0)) * rf * rf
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
			if y > 1.52:
				zone = "head"
				mult = 2.6
			elif y < 0.92:
				zone = "legs"
				mult = 0.72
			elif y < 1.2:
				zone = "torso"
				mult = 1.0
			var dmg: float = b.damage * mult
			hit_unit.hp -= dmg
			hit_unit.hit_t = sim_time
			hit_unit.hit_dir = b.vel.normalized()
			var lethal = hit_unit.hp <= 0.0
			bullet_hit.emit(hit_unit, zone, point, b.vel.normalized(), dmg, lethal)
			_kill_bullet(b)
			if lethal:
				_die(hit_unit, b.team, b.vel, b.shooter)
			continue
		if not wall.is_empty():
			wall_impact.emit(wall.point, wall.normal)
			_kill_bullet(b)
			continue
		if b.ttl <= 0.0:
			_kill_bullet(b)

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
	if order in ["attack", "defend", "flank"]:
		unit.order = order
		unit.move_order = null

func remove_unit(u) -> void:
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
	casualties = {"blue": 0, "red": 0}
	score = {"blue": 0, "red": 0}
	sim_time = 0.0
	running = false
	for b in bullets:
		b.alive = false
	_free_bullets.clear()
	for b in bullets:
		_free_bullets.append(b)

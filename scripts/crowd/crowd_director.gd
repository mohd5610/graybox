extends Node3D
## Two-tier ambient crowd for the City Block map (and any map exposing
## `crowd_anchors`).
##
## Tier A: up to 64 lightweight ambient people (ambient_person.gd) that walk
##   the anchor routes, sit on the benches, work at the office desks, stand
##   on their phones and idle around the block. They are posed with the shared
##   Rig and drawn with 15 per-part MultiMeshes + one phone MultiMesh, with
##   two static proxy collision bodies each.
## Tier B: when an ambient is shot or caught in a blast it is promoted to a
##   full dummy (main.spawn_crowd_promoted) frozen in the exact pose the player
##   saw, and the hit is forwarded to it. Promoted bodies are capped
##   (MAX_ACTIVE alive, MAX_DEAD corpses) so the physics cost stays bounded;
##   calm far-away survivors are demoted back to ambient and old corpses are
##   cleaned up. Vacancies are refilled continuously so the crowd stays at
##   TARGET people (or more when the player adds some with the spawn key).

const RigScript := preload("res://scripts/dummy/rig.gd")
const AmbientPersonScript := preload("res://scripts/crowd/ambient_person.gd")
const AIBrain := preload("res://scripts/dummy/ai.gd")

const PART_NAMES := [
	"pelvis", "torso", "head",
	"upperarm_l", "forearm_l", "hand_l", "upperarm_r", "forearm_r", "hand_r",
	"thigh_l", "shin_l", "foot_l", "thigh_r", "shin_r", "foot_r",
]
const TARGET := 64
const MAX_SLOTS := 72
const MAX_ACTIVE := 14
const MAX_DEAD := 5
const DEAD_MAX_AGE := 26.0
## route walker split (perimeter, plaza, office_south, west_street, southwest)
const WALKER_QUOTA := [10, 5, 8, 4, 7]

const STARTLE_WALKER_DIST := 22.0
const STARTLE_STATIC_DIST := 24.0
const FLEE_CONVERT_RANGE := 8.0
const COWER_MIN := 2.5
const COWER_MAX := 5.5
const FLEE_MIN := 2.5
const FLEE_MAX := 7.5
const CASUALTY_DIST := 7.5

var host = null
var target := TARGET
var max_active := MAX_ACTIVE

var routes: Array = []
var sit_spots: Array = []
var work_spots: Array = []
var phone_spots: Array = []
var idle_spots: Array = []
var _spot_used: Dictionary = {"work": [], "sit": [], "phone": [], "idle": []}

var ambients: Array = []
var promoted: Array = []
var parts_mm: Dictionary = {}
var mm_phone: MultiMesh

var _frame := 0
var _started := false
var _stopped := false
var _seen_serial := 0
var _rng := RandomNumberGenerator.new()
var _clock := 0.0
var _topup_t := 0.0
var _phones_dirty := true
var _dead_since: Dictionary = {}

func _ready() -> void:
	_rng.seed = 20261220
	_setup_visuals()

func setup(host_, anchors_: Dictionary) -> void:
	host = host_
	var a: Dictionary = anchors_ if anchors_ != null else {}
	var rlist: Array = a.get("routes", [])
	var slist: Array = a.get("sit_spots", [])
	var wlist: Array = a.get("work_spots", [])
	var plist: Array = a.get("phone_spots", [])
	var ilist: Array = a.get("idle_spots", [])
	# keep raw anchors; heights are sampled on the first physics frames
	set_meta("raw_anchors", {"routes": rlist, "sit_spots": slist, "work_spots": wlist, "phone_spots": plist, "idle_spots": ilist})

# ---------------------------------------------------------------- visuals

func _setup_visuals() -> void:
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.albedo_color = Color(1, 1, 1)
	mat.roughness = 0.62
	mat.metallic_specular = 0.35
	var aabb := AABB(Vector3(-26.0, -1.0, -26.0), Vector3(52.0, 8.0, 52.0))
	for n: String in PART_NAMES:
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		var res_path := "res://assets/rthro/parts/" + n + ".res"
		if ResourceLoader.exists(res_path):
			mm.mesh = load(res_path)
		else:
			var bm := BoxMesh.new()
			bm.size = Vector3(0.12, 0.3, 0.12)
			mm.mesh = bm
		mm.instance_count = MAX_SLOTS
		mm.visible_instance_count = 0
		var mmi := MultiMeshInstance3D.new()
		mmi.name = "MM_" + n
		mmi.multimesh = mm
		mmi.material_override = mat
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mmi.custom_aabb = aabb
		add_child(mmi)
		parts_mm[n] = mm

	mm_phone = MultiMesh.new()
	mm_phone.transform_format = MultiMesh.TRANSFORM_3D
	var pm := BoxMesh.new()
	pm.size = AmbientPersonScript.PHONE_BOX
	mm_phone.mesh = pm
	mm_phone.instance_count = MAX_SLOTS
	mm_phone.visible_instance_count = 0
	var pmat := StandardMaterial3D.new()
	pmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	pmat.albedo_color = Color(0.62, 0.82, 1.0)
	var pmi := MultiMeshInstance3D.new()
	pmi.name = "MM_phone"
	pmi.multimesh = mm_phone
	pmi.material_override = pmat
	pmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	pmi.custom_aabb = aabb
	add_child(pmi)

func write_ambient(a) -> void:
	var s: int = a.slot
	if s < 0 or s >= MAX_SLOTS:
		return
	var gb := Basis(Vector3.UP, a.yaw)
	var go: Vector3 = a.position
	var sb: Basis = a.scale_basis
	var xf: Dictionary = a.xf
	for n: String in PART_NAMES:
		if not xf.has(n):
			continue
		var t: Transform3D = xf[n]
		var fb: Basis = gb * t.basis * sb
		var fo: Vector3 = go + gb * t.origin
		(parts_mm[n] as MultiMesh).set_instance_transform(s, Transform3D(fb, fo))

func phones_dirty() -> void:
	_phones_dirty = true

func _update_phones() -> void:
	_phones_dirty = false
	if mm_phone == null:
		return
	mm_phone.visible_instance_count = mm_phone.instance_count
	var count := 0
	for a in ambients:
		if count >= MAX_SLOTS:
			break
		if not a.phone_visible:
			continue
		var gb := Basis(Vector3.UP, a.yaw)
		var pl: Transform3D = a.phone_local
		var t := Transform3D(gb * pl.basis, a.position + gb * pl.origin)
		mm_phone.set_instance_transform(count, t)
		count += 1
	mm_phone.visible_instance_count = count

# ---------------------------------------------------------------- ground / anchors

func _ground(space: PhysicsDirectSpaceState3D, x: float, z: float) -> float:
	var q := PhysicsRayQueryParameters3D.create(Vector3(x, 2.0, z), Vector3(x, -2.0, z), 1)
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return 0.12
	return (hit.position as Vector3).y

func _sample_ground() -> void:
	var space := get_world_3d().direct_space_state
	var raw: Dictionary = get_meta("raw_anchors", {})
	routes.clear()
	for rd in raw.get("routes", []):
		var rp: Array = rd.get("pts", [])
		var pts: Array = []
		for p in rp:
			pts.append(Vector3(p.x, _ground(space, p.x, p.z), p.z))
		if pts.size() < 2:
			continue
		var loop: bool = bool(rd.get("loop", false))
		if loop:
			pts.append(pts[0])
		var cum := PackedFloat32Array()
		cum.resize(pts.size())
		cum[0] = 0.0
		for i in range(1, pts.size()):
			var d: Vector3 = pts[i] - pts[i - 1]
			cum[i] = cum[i - 1] + Vector2(d.x, d.z).length()
		routes.append({
			"name": String(rd.get("name", "")), "loop": loop, "pts": pts,
			"cum": cum, "total": maxf(cum[pts.size() - 1], 0.01),
		})
	for kind: String in ["sit", "work", "phone", "idle"]:
		var key := kind + "_spots"
		var out: Array = []
		for s in raw.get(key, []):
			var p: Vector3 = s.pos
			var sp: Dictionary = s.duplicate()
			sp["pos"] = Vector3(p.x, _ground(space, p.x, p.z), p.z)
			out.append(sp)
		_spot_used[kind] = []
		for i in out.size():
			_spot_used[kind].append(false)
		match kind:
			"sit": sit_spots = out
			"work": work_spots = out
			"phone": phone_spots = out
			"idle": idle_spots = out

## Position and direction along route `ri` at arc length `s` (metres).
func sample_route(ri: int, s: float) -> Dictionary:
	var r: Dictionary = routes[ri]
	var pts: Array = r.pts
	var cum: PackedFloat32Array = r.cum
	var total: float = r.total
	if bool(r.loop):
		s = fposmod(s, total)
	else:
		s = clampf(s, 0.0, total)
	var segs: int = pts.size() - 1
	var i := 0
	while i < segs - 1 and s > cum[i + 1]:
		i += 1
	var seg_len: float = maxf(cum[i + 1] - cum[i], 0.0001)
	var t := clampf((s - cum[i]) / seg_len, 0.0, 1.0)
	var a: Vector3 = pts[i]
	var b: Vector3 = pts[i + 1]
	var d := b - a
	d.y = 0.0
	return {"pos": a.lerp(b, t), "dir": d.normalized() if d.length() > 0.001 else Vector3.FORWARD}

func _spots_of(kind: String) -> Array:
	match kind:
		"sit": return sit_spots
		"work": return work_spots
		"phone": return phone_spots
		"idle": return idle_spots
	return []

# ---------------------------------------------------------------- spawning

func _make_ambient():
	var a = AmbientPersonScript.new()
	a.director = self
	var sd := int(_rng.randi() & 0x7fffffff)
	var hh := _rng.randf_range(0.92, 1.08)
	var bb := _rng.randf_range(0.88, 1.15)
	var pers: String = ["normal", "normal", "tough", "panicky"][_rng.randi() % 4]
	a.setup(self, sd, hh, bb, pers)
	a.ai_enabled = bool(host.ai_on) if host != null else true
	add_child(a)
	return a

func _register_ambient(a) -> void:
	var s: int = ambients.size()
	a.slot = s
	ambients.append(a)
	var count := ambients.size()
	for n: String in PART_NAMES:
		var mm: MultiMesh = parts_mm[n]
		mm.set_instance_color(s, a.skin)
		mm.visible_instance_count = count
	if host != null:
		host.register_crowd_person(a)

func _spawn_static(kind: String, idx: int) -> void:
	var spots: Array = _spots_of(kind)
	if idx < 0 or idx >= spots.size() or ambients.size() >= MAX_SLOTS:
		return
	var a = _make_ambient()
	_register_ambient(a)
	var spot: Dictionary = spots[idx]
	match kind:
		"work": a.build_work(idx, spot)
		"sit": a.build_sit(idx, spot)
		"phone": a.build_phone(idx, spot)
		"idle": a.build_idle(idx, spot)
	var used: Array = _spot_used.get(kind, [])
	if idx < used.size():
		used[idx] = true
	_phones_dirty = true

func _spawn_walker(ri: int, s0: float, dir0: float) -> void:
	if ri < 0 or ri >= routes.size() or ambients.size() >= MAX_SLOTS:
		return
	var a = _make_ambient()
	_register_ambient(a)
	a.build_walk(ri, s0, dir0)

func _fill_initial() -> void:
	if routes.is_empty():
		return
	for i in work_spots.size():
		_spawn_static("work", i)
	for i in sit_spots.size():
		_spawn_static("sit", i)
	for i in phone_spots.size():
		_spawn_static("phone", i)
	for i in idle_spots.size():
		_spawn_static("idle", i)
	var statics: int = ambients.size()
	var walker_n: int = maxi(0, target - statics)
	var total_q := 0.0
	for q in WALKER_QUOTA:
		total_q += float(q)
	var assigned := 0
	for ri in routes.size():
		var q: float = float(WALKER_QUOTA[ri]) if ri < WALKER_QUOTA.size() else 1.0
		var n: int = int(round(float(walker_n) * q / total_q))
		if ri == routes.size() - 1:
			n = walker_n - assigned
		assigned += n
		var total: float = routes[ri].total
		for k in n:
			var frac := (float(k) + _rng.randf_range(0.15, 0.85)) / float(maxi(n, 1))
			var s0 := frac * total
			var dir0 := 1.0 if (_rng.randi() % 2 == 0) else -1.0
			_spawn_walker(ri, s0, dir0)

func _release_spot(a) -> void:
	if a.spot_kind != "" and _spot_used.has(a.spot_kind):
		var arr: Array = _spot_used[a.spot_kind]
		if a.spot_idx >= 0 and a.spot_idx < arr.size():
			arr[a.spot_idx] = false
	a.spot_kind = ""
	a.spot_idx = -1

## Rebuild which static spots are taken from the surviving ambients. Used when
## a body vanished without going through _remove_ambient_at (e.g. a scripted
## clear freed the node), so its bench/desk/phone spot is not lost forever.
func _rebuild_spot_used() -> void:
	for kind in _spot_used:
		var arr: Array = _spot_used[kind]
		for i in arr.size():
			arr[i] = false
	for a in ambients:
		if not is_instance_valid(a) or a.removed:
			continue
		if a.spot_kind != "" and _spot_used.has(a.spot_kind):
			var arr: Array = _spot_used[a.spot_kind]
			if a.spot_idx >= 0 and a.spot_idx < arr.size():
				arr[a.spot_idx] = true

func _nearest_route_point(pos: Vector3) -> Array:
	var best_ri := 0
	var best_s := 0.0
	var best_d := 1e18
	for ri in routes.size():
		var r: Dictionary = routes[ri]
		var pts: Array = r.pts
		var cum: PackedFloat32Array = r.cum
		for i in pts.size() - 1:
			var a: Vector3 = pts[i]
			var b: Vector3 = pts[i + 1]
			var ab := Vector2(b.x - a.x, b.z - a.z)
			var l2 := ab.length_squared()
			if l2 < 0.0001:
				continue
			var ap := Vector2(pos.x - a.x, pos.z - a.z)
			var t := clampf(ap.dot(ab) / l2, 0.0, 1.0)
			var q := Vector2(a.x, a.z) + ab * t
			var dd := q.distance_squared_to(Vector2(pos.x, pos.z))
			if dd < best_d:
				best_d = dd
				best_ri = ri
				best_s = float(cum[i]) + (float(cum[i + 1]) - float(cum[i])) * t
	return [best_ri, best_s]

func _spawn_replacement() -> void:
	if routes.is_empty() or ambients.size() >= MAX_SLOTS:
		return
	for kind: String in ["work", "sit", "phone", "idle"]:
		var spots: Array = _spots_of(kind)
		var used: Array = _spot_used.get(kind, [])
		for i in spots.size():
			if i < used.size() and not bool(used[i]):
				_spawn_static(kind, i)
				return
	# all spots taken: add a walker on the least populated route, farthest from the player
	var counts: Array = []
	counts.resize(routes.size())
	counts.fill(0)
	for a in ambients:
		if a.mode == "walk" and a.route_i >= 0 and a.route_i < routes.size():
			counts[a.route_i] += 1
	var best_ri := 0
	var best_ratio := 1e9
	for ri in routes.size():
		var quota := float(WALKER_QUOTA[ri]) if ri < WALKER_QUOTA.size() else 1.0
		var ratio: float = float(counts[ri]) / maxf(quota, 0.001)
		if ratio < best_ratio:
			best_ratio = ratio
			best_ri = ri
	var total: float = routes[best_ri].total
	var pp := Vector3.ZERO
	if host != null and host.player != null and is_instance_valid(host.player):
		pp = host.player.global_position
	var best_s := _rng.randf_range(0.0, total)
	var best_d := -1.0
	for k in 10:
		var s_test := total * (float(k) + _rng.randf()) / 10.0
		var p_test: Vector3 = sample_route(best_ri, s_test).pos
		var dd := (p_test.x - pp.x) * (p_test.x - pp.x) + (p_test.z - pp.z) * (p_test.z - pp.z)
		if dd > best_d:
			best_d = dd
			best_s = s_test
	var dir0 := 1.0 if (_rng.randi() % 2 == 0) else -1.0
	_spawn_walker(best_ri, best_s, dir0)

func _topup(delta: float) -> void:
	var active: int = ambients.size() + promoted.size()
	var deficit: int = target - active
	if deficit <= 0:
		_topup_t = 0.0
		return
	_topup_t -= delta
	if _topup_t > 0.0:
		return
	if deficit > 12:
		# refilling a cleared street: as fast as possible
		_topup_t = 0.0
		for k in 8:
			if ambients.size() + promoted.size() < target and ambients.size() < MAX_SLOTS:
				_spawn_replacement()
	else:
		_topup_t = 0.15
		_spawn_replacement()

# ---------------------------------------------------------------- removal / promotion

func _remove_ambient_at(idx: int) -> void:
	if idx < 0 or idx >= ambients.size():
		return
	var a = ambients[idx]
	if a.slot >= 0:
		_release_spot(a)
	var last = ambients.pop_back()
	if idx < ambients.size():
		ambients[idx] = last
		last.slot = idx
		for n: String in PART_NAMES:
			(parts_mm[n] as MultiMesh).set_instance_color(idx, last.skin)
		write_ambient(last)
	var count := ambients.size()
	for n: String in PART_NAMES:
		(parts_mm[n] as MultiMesh).visible_instance_count = count
	a.slot = -1
	a.removed = true
	if host != null:
		host.unregister_crowd_person(a)
	if is_instance_valid(a):
		a.queue_free()
	_phones_dirty = true

func _prune() -> void:
	var i := ambients.size() - 1
	var dropped := false
	while i >= 0:
		var a = ambients[i]
		if not is_instance_valid(a) or a.removed or a.is_queued_for_deletion():
			if is_instance_valid(a) and not a.removed:
				a.removed = true
				a.slot = -1
				_release_spot(a)
				# keep the host roster in step with the crowd
				if host != null:
					host.unregister_crowd_person(a)
			# a freed body can no longer say which spot it held, so the spot
			# table is rebuilt from the survivors below
			if not is_instance_valid(a):
				dropped = true
			var last = ambients.pop_back()
			if i < ambients.size():
				ambients[i] = last
				last.slot = i
				for n: String in PART_NAMES:
					(parts_mm[n] as MultiMesh).set_instance_color(i, last.skin)
				write_ambient(last)
			_phones_dirty = true
		i -= 1
	if dropped:
		_rebuild_spot_used()
	if _phones_dirty:
		var count := ambients.size()
		for n: String in PART_NAMES:
			(parts_mm[n] as MultiMesh).visible_instance_count = count
	var j := promoted.size() - 1
	while j >= 0:
		var d = promoted[j]
		if not is_instance_valid(d):
			promoted.remove_at(j)
		elif d.is_queued_for_deletion():
			# queued for deletion by someone else: unregister it so the host
			# roster and counters do not keep a body that is about to vanish
			promoted.remove_at(j)
			_dead_since.erase(d.get_instance_id())
			if host != null:
				host.retire_crowd_person(d, not d.dead)
		j -= 1
	if not _dead_since.is_empty():
		var alive_ids := {}
		for d in promoted:
			alive_ids[d.get_instance_id()] = true
		for id in _dead_since.keys():
			if not alive_ids.has(id):
				_dead_since.erase(id)

## Promote ambient `a` to a full dummy held in its current pose, then pass
## the hit on to it.
func promote(a, part: String, world_pos: Vector3, dir: Vector3, damage: float, impulse := 1.0) -> void:
	if _stopped or host == null or a == null or not is_instance_valid(a) or a.removed or a.slot < 0:
		return
	var idx: int = a.slot
	if idx >= ambients.size() or ambients[idx] != a:
		return
	var pos: Vector3 = a.position
	var yaw: float = a.yaw
	var cfg: Dictionary = a.cfg()
	var hold: Dictionary = a.xf.duplicate()
	_remove_ambient_at(idx)
	var d = host.spawn_crowd_promoted(pos, yaw, cfg, hold)
	if d == null:
		return
	promoted.append(d)
	d.take_hit(part, world_pos, dir, damage, impulse)

func promote_blast(a, center: Vector3, radius: float, power := 1.0) -> void:
	if _stopped or host == null or a == null or not is_instance_valid(a) or a.removed or a.slot < 0:
		return
	var idx: int = a.slot
	if idx >= ambients.size() or ambients[idx] != a:
		return
	var yb := Basis(Vector3.UP, a.yaw)
	var torso_local: Vector3 = ((a.xf["torso"] as Transform3D).origin + (a.xf["pelvis"] as Transform3D).origin) * 0.5
	var tw: Vector3 = a.position + yb * torso_local
	if tw.distance_to(center) > radius:
		return
	var pos: Vector3 = a.position
	var yaw: float = a.yaw
	var cfg: Dictionary = a.cfg()
	var hold: Dictionary = a.xf.duplicate()
	_remove_ambient_at(idx)
	var d = host.spawn_crowd_promoted(pos, yaw, cfg, hold)
	if d == null:
		return
	promoted.append(d)
	d.blast(center, radius, power)

## A standing static breaks and bolts along the nearest route.
func convert_to_flee(a, threat: Vector3, dur: float) -> void:
	if a == null or not is_instance_valid(a) or a.removed:
		return
	if a.mode not in ["phone", "idle"] or a.indoor or routes.is_empty():
		return
	var nr: Array = _nearest_route_point(a.position)
	var ri: int = nr[0]
	var s0: float = nr[1]
	var pa: Vector3 = sample_route(ri, s0 + 0.5).pos
	var pb: Vector3 = sample_route(ri, s0 - 0.5).pos
	var da := (pa.x - threat.x) * (pa.x - threat.x) + (pa.z - threat.z) * (pa.z - threat.z)
	var db := (pb.x - threat.x) * (pb.x - threat.x) + (pb.z - threat.z) * (pb.z - threat.z)
	var dir0 := 1.0 if da >= db else -1.0
	_release_spot(a)
	a.begin_flee_walk(ri, s0, dir0, dur)
	_phones_dirty = true

# ---------------------------------------------------------------- panic events

func _drain_events() -> void:
	var latest: int = AIBrain.latest_serial()
	if latest == _seen_serial:
		return
	var evs: Array = AIBrain.events_since(_seen_serial)
	_seen_serial = latest
	for e in evs:
		var kind: String = String(e.get("kind", ""))
		match kind:
			"shot":
				var from: Vector3 = e.a
				for a in ambients:
					if a.removed or not a.ai_enabled:
						continue
					var d := Vector2(a.position.x - from.x, a.position.z - from.z).length()
					if a.mode == "walk":
						if d < STARTLE_WALKER_DIST:
							a.startle(from, _rng.randf_range(FLEE_MIN, FLEE_MAX), true, FLEE_CONVERT_RANGE)
					elif d < STARTLE_STATIC_DIST:
						a.startle(from, _rng.randf_range(COWER_MIN, COWER_MAX), true, FLEE_CONVERT_RANGE)
			"noise":
				var pos: Vector3 = e.a
				var loud: float = float(e.get("loud", 2.0)) * 1.1
				for a in ambients:
					if a.removed or not a.ai_enabled:
						continue
					var d := Vector2(a.position.x - pos.x, a.position.z - pos.z).length()
					if d < loud:
						a.startle(pos, _rng.randf_range(COWER_MIN, COWER_MAX + 1.0), true, FLEE_CONVERT_RANGE)
			"hurt", "death":
				var pos: Vector3 = e.a
				for a in ambients:
					if a.removed or not a.ai_enabled:
						continue
					var d := Vector2(a.position.x - pos.x, a.position.z - pos.z).length()
					if d > 0.6 and d < CASUALTY_DIST:
						a.startle(pos, _rng.randf_range(COWER_MIN, FLEE_MAX), true, FLEE_CONVERT_RANGE)

# ---------------------------------------------------------------- promoted dummies

func _retire_promoted(d, was_alive: bool) -> void:
	promoted.erase(d)
	var id: int = d.get_instance_id() if is_instance_valid(d) else -1
	if id >= 0:
		_dead_since.erase(id)
	if is_instance_valid(d) and host != null:
		host.retire_crowd_person(d, was_alive)

func _manage_promoted() -> void:
	while true:
		var alive: Array = []
		for d in promoted:
			if is_instance_valid(d) and not d.dead:
				alive.append(d)
		if alive.size() <= max_active:
			break
		var best = null
		var best_score := -1e9
		var pp := Vector3.ZERO
		if host != null and host.player != null and is_instance_valid(host.player):
			pp = host.player.global_position
		for d in alive:
			if d.ragdoll or not (d.state in ["idle", "stagger"]):
				continue
			if d.out_cold or d.blood < 0.75:
				continue
			var alarm: float = d.ai.alarm if d.ai != null else 0.0
			if alarm > 0.35:
				continue
			var dist := Vector2(d.global_position.x - pp.x, d.global_position.z - pp.z).length()
			if dist < 8.0:
				continue
			var score: float = dist - alarm * 20.0
			if score > best_score:
				best_score = score
				best = d
		if best == null:
			# fallback: retire the farthest alive promoted dummy even if not calm
			var fallback = null
			var best_dist := -1.0
			for d in alive:
				if d.ragdoll:
					continue
				var dd := Vector2(d.global_position.x - pp.x, d.global_position.z - pp.z).length()
				if dd > best_dist:
					best_dist = dd
					fallback = d
			if fallback == null and alive.size() > 0:
				fallback = alive[0]
			if fallback == null:
				break
			_retire_promoted(fallback, true)
		else:
			_retire_promoted(best, true)
	# old corpses are cleaned up; at most MAX_DEAD dead bodies stay around
	var dead_arr: Array = []
	for d in promoted:
		if is_instance_valid(d) and d.dead:
			dead_arr.append(d)
	for d in dead_arr:
		var id: int = d.get_instance_id()
		if not _dead_since.has(id):
			_dead_since[id] = _clock
	if dead_arr.size() > MAX_DEAD:
		dead_arr.sort_custom(func(a, b): return float(_dead_since.get(a.get_instance_id(), 0.0)) < float(_dead_since.get(b.get_instance_id(), 0.0)))
		for k in range(0, dead_arr.size() - MAX_DEAD):
			_retire_promoted(dead_arr[k], false)
	for d in promoted.duplicate():
		if not is_instance_valid(d) or not d.dead:
			continue
		var id: int = d.get_instance_id()
		if _clock - float(_dead_since.get(id, _clock)) > DEAD_MAX_AGE:
			_retire_promoted(d, false)

# ---------------------------------------------------------------- loop

func _physics_process(delta: float) -> void:
	if _stopped or host == null:
		return
	_frame += 1
	if not _started:
		if _frame >= 2:
			_sample_ground()
			_fill_initial()
			_started = true
			_seen_serial = AIBrain.latest_serial()
			_update_phones()
		return
	_clock += delta
	_prune()
	if _phones_dirty:
		_update_phones()
	var pp := Vector3.ZERO
	if host.player != null and is_instance_valid(host.player):
		pp = host.player.global_position
	for a in ambients:
		if a.slot >= 0 and not a.removed:
			a.tick(delta, pp)
	_drain_events()
	_manage_promoted()
	_topup(delta)

## Tear the crowd down. Idempotent: every ambient is unregistered from the
## host before it is freed, every promoted dummy is handed back through the
## host's retire path, and the spot table is released, so nothing the host
## keeps (people roster, aim target, counters) points at a dead crowd.
func stop() -> void:
	if _stopped:
		return
	_stopped = true
	set_physics_process(false)
	for a in ambients:
		if is_instance_valid(a):
			a.removed = true
			a.slot = -1
			if host != null:
				host.unregister_crowd_person(a)
			a.queue_free()
	ambients.clear()
	for d in promoted.duplicate():
		if host != null:
			_retire_promoted(d, is_instance_valid(d) and not d.dead)
		else:
			promoted.erase(d)
			if is_instance_valid(d):
				d.queue_free()
	promoted.clear()
	_dead_since.clear()
	for kind in _spot_used:
		var used: Array = _spot_used[kind]
		for i in used.size():
			used[i] = false
	host = null
	if mm_phone != null:
		mm_phone.visible_instance_count = 0
	for n: String in PART_NAMES:
		if parts_mm.has(n):
			(parts_mm[n] as MultiMesh).visible_instance_count = 0
	_phones_dirty = true

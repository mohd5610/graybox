extends Node3D
## War mode: builds the map, runs the fixed-timestep battle, and handles the
## tactical camera, spawning and unit selection. The simulation is stepped on a
## fixed clock and the view is interpolated from it, so pause and 0.5x / 2x are
## exact rather than approximate.

signal menu_requested

const Data = preload("res://scripts/war/war_data.gd")
const SimScript = preload("res://scripts/war/war_sim.gd")
const MapScript = preload("res://scripts/war/graybox_map.gd")
const SoldierScript = preload("res://scripts/war/war_soldier_view.gd")
const FxScript = preload("res://scripts/war/war_fx.gd")
const AvatarScript = preload("res://scripts/war/war_avatar.gd")
const HudScript = preload("res://scripts/war/war_hud.gd")
const CorpseScript = preload("res://scripts/war/war_corpses.gd")

const DT = 1.0 / 60.0

var sim
var fx
var corpses
var hud
var map
var avatar
var camera: Camera3D
var views: Dictionary = {}
var _gun_voices := 0
var _impact_voices := 0
var _step_voices := 0
var _crack_cd := 0.0
var _trail_voices := 0
var _step_t: Dictionary = {}
var _wound_marks: Dictionary = {}
var _trail_t: Dictionary = {}
var _ambience: AudioStreamPlayer
var selected: Array = []

var paused = false
var speed = 1.0
var _accum = 0.0
var _active = true

# camera rig
var _focus = Vector3(0, 0, 0)
var _focus_target = Vector3(0, 0, 0)
var _yaw = 0.0
var _yaw_target = 0.0
var _pitch = 0.34
var _pitch_target = 0.34
var _dist = 15.0
var _dist_target = 15.0
var debug_focus = null
var _cam_pos = Vector3.ZERO
var _cam_look = Vector3.ZERO

# input state
var _rmb = false
var formation := "line"       # how a group spreads out when told to move
var focus_mode := false       # next click on an enemy marks him as the target
var _drag_start = Vector2.ZERO
var _dragging = false
var _select_rect: Control

# spawn arming
var armed_key = ""
var armed_team = "blue"
var armed_order = "attack"
var armed_qty = 1

func setup(game_ui) -> void:
	# Idempotent: a second setup() would build a duplicate map/HUD and double
	# every scene child, so a battle that already exists is left alone.
	if sim != null or not _active:
		return
	_active = true
	map = MapScript.new()
	map.name = "GrayBoxMap"
	add_child(map)
	map.build()

	sim = SimScript.new()
	sim.boxes = map.colliders
	sim.slopes = map.ramps
	avatar = AvatarScript.new()
	avatar.name = "PlayerAvatar"
	add_child(avatar)
	avatar.setup(Vector3(0, 0, 11), "blue")
	_focus_target = avatar.pos + Vector3(0, 1.5, 0)
	_focus = _focus_target
	fx = FxScript.new()
	fx.name = "Fx"
	add_child(fx)
	fx.setup()
	# a low bed of distant war under everything, so silence never creeps in
	_ambience = FX.make_ambience(self, -21.0)

	corpses = CorpseScript.new()
	corpses.name = "Corpses"
	add_child(corpses)

	_build_camera()
	hud = HudScript.new()
	add_child(hud)
	hud.setup(self)

	# Connect once: setup() is only called once today, but a duplicate connect
	# would make every shot and death fire its handler twice.
	if not sim.fired.is_connected(_on_fired):
		sim.fired.connect(_on_fired)
	if not sim.bullet_hit.is_connected(_on_bullet_hit):
		sim.bullet_hit.connect(_on_bullet_hit)
	if not sim.wall_impact.is_connected(_on_wall_impact):
		sim.wall_impact.connect(_on_wall_impact)
	if not sim.unit_died.is_connected(_on_unit_died):
		sim.unit_died.connect(_on_unit_died)

	_select_rect = Control.new()
	_select_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_select_rect.visible = false
	var sel_layer = CanvasLayer.new()
	sel_layer.layer = 5
	add_child(sel_layer)
	sel_layer.add_child(_select_rect)
	_select_rect.draw.connect(_draw_select_rect)
	_select_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	_sync_hud(true)

# ---------------------------------------------------------------- world

func _build_camera() -> void:
	camera = Camera3D.new()
	camera.name = "WarCamera"
	camera.fov = 48.0
	camera.far = 320.0
	camera.near = 0.1
	add_child(camera)
	_update_camera(true)
	camera.make_current()

# ---------------------------------------------------------------- loop

func _process(delta: float) -> void:
	_gun_voices = 0
	_impact_voices = 0
	_step_voices = 0
	_crack_cd = maxf(0.0, _crack_cd - delta)
	_trail_voices = 0
	if not _active or sim == null:
		return
	_update_camera_input(delta)
	if corpses != null and not paused:
		corpses.step(delta)
	var steps = 0
	if not paused and sim.running:
		_accum += minf(delta, 0.2) * speed
		while _accum >= DT and steps < 12:
			sim.step(DT)
			_accum -= DT
			steps += 1
		if steps >= 12:
			_accum = 0.0
	if steps > 0:
		_sync_views(true)
		fx.step(DT * steps)
	var alpha = clampf(_accum / DT, 0.0, 1.0) if (sim.running and not paused) else 1.0
	_update_camera(false)
	_sync_views(false, alpha)
	fx.sync(sim.bullets, alpha, camera.global_transform.basis.orthonormalized())
	_sync_hud(false)
	_audio_pass(delta)

func _sync_views(just_stepped: bool, alpha = 1.0) -> void:
	if sim == null or camera == null:
		return
	var cam_pos = camera.global_position
	for u in sim.units:
		if u.ragdolled:
			continue
		var v = views.get(u.id)
		# A view can be freed by the death path between frames; forget it and
		# build a fresh one instead of calling into a stale instance.
		if v != null and not is_instance_valid(v):
			views.erase(u.id)
			v = null
		if v == null:
			if u.corpse_slot == -2:
				continue
			v = SoldierScript.new()
			add_child(v)
			v.setup(u)
			views[u.id] = v
		if just_stepped:
			continue
		if u.corpse_slot == -2:
			if is_instance_valid(v):
				v.queue_free()
			views.erase(u.id)
			continue
		var d: float = cam_pos.distance_to(u.pos)
		v.sync(alpha, d, paused, sim.sim_time)

# ---------------------------------------------------------------- camera

func _update_camera_input(delta: float) -> void:
	var move = Vector2.ZERO
	if Input.is_key_pressed(KEY_W) or Input.is_key_pressed(KEY_UP):
		move.y -= 1.0
	if Input.is_key_pressed(KEY_S) or Input.is_key_pressed(KEY_DOWN):
		move.y += 1.0
	if Input.is_key_pressed(KEY_A) or Input.is_key_pressed(KEY_LEFT):
		move.x -= 1.0
	if Input.is_key_pressed(KEY_D) or Input.is_key_pressed(KEY_RIGHT):
		move.x += 1.0
	if avatar != null and not paused:
		var moved = false
		if move.length() > 0.01:
			var forward = Vector3(-sin(_yaw), 0.0, -cos(_yaw))
			var right = Vector3(-forward.z, 0.0, forward.x)
			var dir = (right * move.x + forward * -move.y).normalized()
			var speed = 4.7
			var p: Vector3 = avatar.pos
			var nx: Vector3 = Vector3(p.x + dir.x * speed * delta, p.y, p.z)
			if not sim._solid(nx, 0.42):
				p.x = nx.x
			var nz: Vector3 = Vector3(p.x, p.y, p.z + dir.z * speed * delta)
			if not sim._solid(nz, 0.42):
				p.z = nz.z
			p = MapScript.clamp_to_map(p)
			# the player walks the same ground the soldiers do
			p.y = sim.ground_h(p.x, p.z, p.y)
			avatar.pos = p
			avatar.advance(delta, true, atan2(-dir.x, -dir.z))
			moved = true
		if not moved:
			avatar.advance(delta, false, avatar.yaw)
	if avatar != null:
		_focus_target = avatar.pos + Vector3(0, 1.5, 0)
	if debug_focus != null:
		_focus_target = debug_focus
	_update_camera(false)

func _update_camera(snap: bool) -> void:
	var k = 1.0 if snap else 0.22
	_focus = _focus.lerp(_focus_target, k)
	_yaw = lerp_angle(_yaw, _yaw_target, k)
	_pitch = lerpf(_pitch, _pitch_target, k)
	_dist = lerpf(_dist, _dist_target, k)
	var cp = cos(_pitch)
	var offset = Vector3(sin(_yaw) * cp, sin(_pitch), cos(_yaw) * cp) * _dist
	var target_pos = _focus + offset
	camera.global_position = target_pos
	camera.look_at(_focus, Vector3.UP)

# ---------------------------------------------------------------- input

func _unhandled_input(event: InputEvent) -> void:
	if not _active:
		return
	if event is InputEventMouseButton:
		_handle_mouse_button(event)
	elif event is InputEventMouseMotion and _rmb:
		_yaw_target -= event.relative.x * 0.006
		_pitch_target = clampf(_pitch_target + event.relative.y * 0.004, 0.06, 1.32)
	elif event is InputEventMouseMotion and _dragging:
		_update_select_rect(event.position)
	elif event is InputEventKey and event.pressed and not event.echo:
		_handle_key(event)

func _handle_mouse_button(mb: InputEventMouseButton) -> void:
	if mb.button_index == MOUSE_BUTTON_RIGHT:
		_rmb = mb.pressed
		return
	if mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
		_dist_target = clampf(_dist_target * 0.88, 3.5, 46.0)
		return
	if mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
		_dist_target = clampf(_dist_target * 1.14, 3.5, 46.0)
		return
	if mb.button_index != MOUSE_BUTTON_LEFT:
		return
	if mb.pressed:
		_drag_start = mb.position
		_dragging = true
		_update_select_rect(mb.position)
	else:
		_dragging = false
		_select_rect.visible = false
		var moved: float = mb.position.distance_to(_drag_start)
		if moved > 7.0:
			_box_select(_drag_start, mb.position)
		else:
			_click(mb.position)

func _handle_key(key: InputEventKey) -> void:
	var kc = key.keycode
	if kc >= KEY_1 and kc <= KEY_7:
		hud.pick_category(kc - KEY_1 + 1)
	elif kc == KEY_BACKSPACE:
		if hud.go_back():
			get_viewport().set_input_as_handled()
	elif kc == KEY_ESCAPE:
		get_viewport().set_input_as_handled()
		if armed_key != "":
			disarm()
		elif not hud.escape():
			request_menu()
	elif kc == KEY_SPACE:
		toggle_pause()
	elif kc == KEY_DELETE:
		delete_selected()
	elif kc == KEY_A and Input.is_key_pressed(KEY_CTRL):
		select_all()
	elif kc == KEY_H:
		set_hold_fire(not _selection_holds_fire())
	elif kc == KEY_F:
		cycle_formation()
	elif kc == KEY_T:
		set_focus_mode(not focus_mode)

func _click(screen_pos: Vector2) -> void:
	if armed_key != "":
		var ground = ground_point(screen_pos)
		if ground != null:
			_spawn(ground)
			return
	var picked = _unit_at(screen_pos)
	# in focus mode a click on an enemy tells the selection who to hunt
	if focus_mode:
		if picked != null and not picked.dead and not selected.is_empty():
			for u in selected:
				if not u.dead:
					u.focus_id = picked.id
			focus_mode = false
			_sync_hud(true)
			return
		focus_mode = false
		_sync_hud(true)
	var shift = Input.is_key_pressed(KEY_SHIFT)
	if picked != null:
		if not shift:
			_clear_selection()
		if not picked.selected:
			picked.selected = true
			selected.append(picked)
			var v = views.get(picked.id)
			if is_instance_valid(v):
				v.set_selected(true)
		_sync_hud(true)
		return
	if selected.is_empty():
		return
	var ground = ground_point(screen_pos)
	if ground == null:
		return
	_move_selected(ground)

func _move_selected(dest: Vector3) -> void:
	var n = selected.size()
	if n == 0:
		return
	# the group keeps its shape on the way: a line faces the direction of travel,
	# a box spreads out, a wedge leads with one point
	var centre := Vector3.ZERO
	for u in selected:
		centre += u.pos
	centre /= float(n)
	var fwd: Vector3 = Vector3(dest.x - centre.x, 0.0, dest.z - centre.z)
	if fwd.length() < 0.1:
		fwd = Vector3(0.0, 0.0, -1.0)
	fwd = fwd.normalized()
	var right: Vector3 = Vector3(-fwd.z, 0.0, fwd.x)
	var spacing := 1.35
	var cols: int = int(ceil(sqrt(float(n))))
	for i in n:
		var u = selected[i]
		if u.dead:
			continue
		var off := Vector3.ZERO
		match formation:
			"line":
				var lat: float = (float(i) - (n - 1) * 0.5) * spacing
				off = right * lat
			"wedge":
				var rank: int = int(ceil(float(i) / 2.0))
				var side: float = 1.0 if i % 2 == 1 else -1.0
				off = right * (float(rank) * spacing * side) - fwd * (float(rank) * spacing * 0.7)
			_:
				var gx: float = float(i % cols) - (cols - 1) * 0.5
				var gz: float = float(i / cols) - (ceil(float(n) / cols) - 1.0) * 0.5
				off = right * (gx * spacing) + fwd * (gz * spacing)
		u.move_order = dest + off
		u.move_order = MapScript.clamp_to_map(u.move_order)
		u.move_order.y = sim.ground_h(u.move_order.x, u.move_order.z, u.move_order.y)

## Player order: the selection stops shooting, or starts again.
func set_hold_fire(on: bool) -> void:
	for u in selected:
		if not u.dead:
			u.hold_fire = on
	_sync_hud(true)

## Player order: cycle how the selection lines up when it moves.
func cycle_formation() -> String:
	var order := ["line", "box", "wedge"]
	var at: int = order.find(formation)
	formation = order[(at + 1) % order.size()]
	_sync_hud(true)
	return formation

func set_focus_mode(on: bool) -> void:
	focus_mode = on
	_sync_hud(true)

func _unit_at(screen_pos: Vector2):
	var best = null
	var best_d = 26.0
	for u in sim.units:
		if u.dead:
			continue
		var p: Vector2 = camera.unproject_position(u.pos + Vector3(0, 1.0, 0))
		if camera.is_position_behind(u.pos + Vector3(0, 1.0, 0)):
			continue
		var d = p.distance_to(screen_pos)
		if d < best_d:
			best_d = d
			best = u
	return best

func _box_select(a: Vector2, b: Vector2) -> void:
	var rect = Rect2(a.min(b), (b - a).abs())
	if not Input.is_key_pressed(KEY_SHIFT):
		_clear_selection()
	var added = 0
	for u in sim.units:
		if u.dead:
			continue
		var wp: Vector3 = u.pos + Vector3(0, 0.9, 0)
		if camera.is_position_behind(wp):
			continue
		if rect.has_point(camera.unproject_position(wp)):
			if not u.selected:
				u.selected = true
				selected.append(u)
				var v = views.get(u.id)
				if is_instance_valid(v):
					v.set_selected(true)
				added += 1
	if added > 0 or rect.size.length() > 0.0:
		_sync_hud(true)

## Where the cursor points in the world. Real surfaces are ray-cast, so
## clicking the deck or a step lands on top of it instead of the floor beneath.
func ground_point(screen_pos: Vector2) -> Variant:
	var from = camera.project_ray_origin(screen_pos)
	var dir = camera.project_ray_normal(screen_pos)
	var q := PhysicsRayQueryParameters3D.create(from, from + dir * 400.0)
	q.collision_mask = 1
	var hit: Dictionary = get_world_3d().direct_space_state.intersect_ray(q)
	if not hit.is_empty():
		var h: Vector3 = hit.position
		var n: Vector3 = hit.normal
		if n.y > 0.55:
			return Vector3(h.x, h.y, h.z)
	var plane = Plane(Vector3.UP, 0.0)
	var flat = plane.intersects_ray(from, dir)
	if flat == null:
		return null
	return Vector3(flat.x, 0.0, flat.z)

# ---------------------------------------------------------------- commands

func select_all() -> void:
	if sim == null:
		return
	_clear_selection()
	for u in sim.units:
		if u.dead:
			continue
		u.selected = true
		selected.append(u)
		var v = views.get(u.id)
		if is_instance_valid(v):
			v.set_selected(true)
	_sync_hud(true)

func _clear_selection() -> void:
	for u in selected:
		if is_instance_valid(u):
			u.selected = false
			var v = views.get(u.id)
			if is_instance_valid(v):
				v.set_selected(false)
	selected.clear()

func _remove_unit(u) -> void:
	if u == null or sim == null:
		return
	sim.remove_unit(u)
	# Defensive: a removed unit must never linger in the selection list.
	u.selected = false
	selected.erase(u)
	var v = views.get(u.id)
	if v != null and is_instance_valid(v):
		v.queue_free()
	views.erase(u.id)
	_step_t.erase(u.id)
	_trail_t.erase(u.id)
	_wound_marks.erase(u.id)

func delete_selected(count := -1) -> void:
	var n: int = selected.size() if count < 0 else mini(count, selected.size())
	for i in n:
		var u = selected.pop_back()
		if u == null:
			continue
		u.selected = false
		_remove_unit(u)
	_sync_hud(true)

func clear_all() -> void:
	if sim == null:
		return
	_clear_selection()
	for u in sim.units.duplicate():
		_remove_unit(u)
	_step_t.clear()
	_trail_t.clear()
	_wound_marks.clear()
	sim.clear()
	if fx != null:
		fx.clear()
	if corpses != null and is_instance_valid(corpses):
		corpses.clear()
	FX.set_paused(paused)
	Gore.set_paused(paused)
	_accum = 0.0
	_sync_hud(true)

## Core mode contract: freeze the sim, corpses and shared effects together.
func set_paused(on: bool) -> void:
	if not _active or paused == on:
		return
	paused = on
	if corpses != null and is_instance_valid(corpses):
		corpses.set_paused(paused)
	FX.set_paused(paused)
	Gore.set_paused(paused)
	_sync_hud(true)

func toggle_pause() -> void:
	set_paused(not paused)

## Core mode contract: ask the host to leave the battle.
func request_menu() -> void:
	if not _active:
		return
	menu_requested.emit()

func set_speed(s: float) -> void:
	speed = s
	_sync_hud(true)

func arm_spawn(unit_key: String, team: String, order: String, qty: int) -> void:
	armed_key = unit_key
	armed_team = team
	armed_order = order
	armed_qty = qty

func disarm() -> void:
	if armed_key == "":
		return
	armed_key = ""
	_sync_hud(true)

func _spawn(at: Vector3) -> void:
	if armed_key == "":
		return
	sim.spawn(armed_key, armed_team, armed_order, MapScript.clamp_to_map(at), armed_qty)
	_sync_hud(true)

func apply_order(order: String) -> void:
	for u in selected:
		if not u.dead:
			sim.set_order(u, order)
	_sync_hud(true)

# ---------------------------------------------------------------- audio pass

## Footfalls for soldiers near the camera and the snap of rounds passing close.
## Both are budgeted per frame so a 300 unit firefight never turns into a wall of
## noise, and both come from the world position of the sound.
func _audio_pass(delta: float) -> void:
	if not _active or camera == null or sim == null:
		return
	var cam_pos: Vector3 = camera.global_position
	# a soldier dragging himself along leaves a line of blood, so a crawl reads
	# as a crawl even from the default camera height
	for u in sim.units:
		if u.dead or u.ragdolled or u.crawl < 0.45:
			if _trail_t.has(u.id):
				_trail_t[u.id] = 0.22
			continue
		var td: float = cam_pos.distance_to(u.pos)
		if td > 34.0:
			continue
		var tt: float = float(_trail_t.get(u.id, 0.0)) - delta
		if tt <= 0.0:
			tt = 0.22
			if _trail_voices < 3:
				_trail_voices += 1
				fx.blood_drip(u.pos, 0.16 if u.leg_hurt > 0.5 else 0.11)
		_trail_t[u.id] = tt
	for u in sim.units:
		if u.dead or u.ragdolled:
			continue
		if u.walk < 0.35:
			if _step_t.has(u.id):
				_step_t[u.id] = 1.0
			continue
		var d: float = cam_pos.distance_to(u.pos)
		if d > 26.0:
			continue
		var t: float = float(_step_t.get(u.id, 1.0)) - delta * (1.6 + u.speed * 0.22)
		if t <= 0.0:
			t = 1.0
			if _step_voices < 4:
				_step_voices += 1
				FX.play_at(self, "step", u.pos, -13.0 - clampf(d * 0.25, 0.0, 8.0), randf_range(0.88, 1.16), 26.0)
		_step_t[u.id] = t
	# rounds cracking past the camera
	if _crack_cd > 0.0:
		return
	for b in sim.bullets:
		if not b.alive:
			continue
		var seg: Vector3 = b.pos - b.prev
		var l2: float = seg.length_squared()
		if l2 < 0.0001:
			continue
		var k: float = clampf((cam_pos - b.prev).dot(seg) / l2, 0.0, 1.0)
		var closest: Vector3 = b.prev + seg * k
		if cam_pos.distance_squared_to(closest) < 6.25:
			FX.play_at(self, "crack", closest, -7.0, randf_range(0.94, 1.1), 40.0)
			_crack_cd = 0.1
			break

# ---------------------------------------------------------------- sim events

func _on_fired(unit, muzzle_pos: Vector3, dirs: Array, weapon: Dictionary) -> void:
	if not _active or fx == null or unit == null:
		return
	var dir: Vector3 = dirs[0] if dirs.size() > 0 else Vector3.FORWARD
	fx.muzzle(muzzle_pos, dir, 1.0 if unit.key != "shotgun_soldier" else 1.5)
	# gunfire: a few voices a frame, quieter with distance, so a big firefight
	# never floods the audio mixer
	if _gun_voices < 3 and camera != null:
		var d: float = camera.global_position.distance_to(muzzle_pos)
		if d < 48.0:
			_gun_voices += 1
			var vol: float = -4.0 - clampf(d * 0.55, 0.0, 24.0)
			var pch: float = randf_range(0.92, 1.06)
			if unit.key == "shotgun_soldier":
				pch *= 0.82
			FX.play("shot", vol, pch)

func _on_bullet_hit(unit, zone: String, point: Vector3, dir: Vector3, _damage: float, _lethal: bool) -> void:
	if not _active or fx == null or unit == null:
		return
	var v = views.get(unit.id)
	if v == null or not is_instance_valid(v):
		return
	var part = "torso"
	if zone == "head":
		part = "head"
	elif zone == "legs":
		part = "thigh_l" if fmod(point.x * 7.0, 2.0) < 1.0 else "thigh_r"
	elif zone == "arm":
		var lat: float = (point.x - unit.pos.x) * cos(unit.yaw) - (point.z - unit.pos.z) * sin(unit.yaw)
		part = "upperarm_r" if lat > 0.0 else "upperarm_l"
	v.add_wound(part, point, dir)
	# remember it: if he dies, these holes are carried onto the body
	var marks: Array = _wound_marks.get(unit.id, [])
	if marks.size() < 12:
		marks.append({"part": part, "point": point, "dir": dir, "damage": 34.0})
		_wound_marks[unit.id] = marks
	fx.blood_burst(point, dir, 6 if zone == "head" else 4)
	if zone == "head":
		fx.blood_mist(point, dir)
	# a wet hit close to the camera: quiet, budgeted with the wall strikes
	if camera != null and _impact_voices < 5:
		var hd: float = camera.global_position.distance_to(point)
		if hd < 24.0:
			_impact_voices += 1
			FX.play_at(self, "squelch", point, -9.0 - clampf(hd * 0.2, 0.0, 8.0), randf_range(0.9, 1.15), 30.0)

func _on_wall_impact(point: Vector3, normal: Vector3) -> void:
	if not _active or fx == null:
		return
	fx.wall_hit(point, normal)
	if camera == null or _impact_voices >= 5:
		return
	var d: float = camera.global_position.distance_to(point)
	if d > 44.0:
		return
	_impact_voices += 1
	FX.play_at(self, "impact", point, -7.0 - clampf(d * 0.16, 0.0, 12.0), randf_range(0.88, 1.14), 44.0)
	# a minority of strikes skip off instead of burying themselves
	if randf() < 0.13:
		FX.play_at(self, "ricochet", point, -11.0 - clampf(d * 0.2, 0.0, 10.0), randf_range(0.82, 1.18), 52.0)

func _on_unit_died(unit) -> void:
	if not _active or unit == null:
		return
	selected.erase(unit)
	if fx != null:
		fx.blood_pool(unit.pos, 1.0)
	_step_t.erase(unit.id)
	_trail_t.erase(unit.id)
	# read the collected marks before clearing them: they are carried onto the corpse
	var marks: Array = _wound_marks.get(unit.id, [])
	_wound_marks.erase(unit.id)
	if camera != null:
		var gd: float = camera.global_position.distance_to(unit.pos)
		if gd < 38.0:
			FX.play_at(self, "grunt", unit.pos + Vector3(0, 1.1, 0), -5.0 - clampf(gd * 0.16, 0.0, 10.0), randf_range(0.86, 1.12), 38.0)
	if is_instance_valid(corpses) and camera != null and corpses.wants(unit.pos, camera.global_position):
		var dir: Vector3 = unit.fall_dir
		# The round that killed it: a fifth of deaths take the head, the rest
		# fold the body around a torso hit.
		var zone := "head" if randf() < 0.2 else "torso"
		var body = corpses.spawn(unit.pos, unit.yaw, unit.team, dir, zone, 1.0 + randf() * 0.5, marks)
		unit.ragdolled = body != null
		# the body dropping near the camera: a soft low thud under the grunt
		if body != null:
			var bd: float = camera.global_position.distance_to(unit.pos)
			if bd < 28.0:
				FX.play_at(self, "thud", unit.pos + Vector3(0, 0.15, 0), -10.0 - clampf(bd * 0.2, 0.0, 8.0), randf_range(0.78, 0.92), 28.0)
		var old = views.get(unit.id)
		if old != null:
			if is_instance_valid(old):
				old.queue_free()
			views.erase(unit.id)
	if fx != null:
		fx.blood_burst(unit.pos + Vector3(0, 0.9, 0), Vector3(0, 1, 0), 7, 0.75)
	_sync_hud(true)

# ---------------------------------------------------------------- hud glue

func _sync_hud(force: bool) -> void:
	if hud == null or not is_instance_valid(hud) or sim == null:
		return
	hud.refresh({
		"blue": sim.alive_count("blue"),
		"red": sim.alive_count("red"),
		"cas_blue": int(sim.casualties["blue"]),
		"cas_red": int(sim.casualties["red"]),
		"score_blue": int(sim.score["blue"]),
		"score_red": int(sim.score["red"]),
		"selected": selected.size(),
		"paused": paused,
		"speed": speed,
		"running": sim.running,
		"armed": armed_key,
		"formation": formation,
		"focus": focus_mode,
		"hold_fire": _selection_holds_fire(),
	}, force)

func _selection_holds_fire() -> bool:
	for u in selected:
		if not u.dead and u.hold_fire:
			return true
	return false

func unit_counts() -> Dictionary:
	var out = {}
	if sim == null:
		return out
	for u in sim.units:
		if u.dead:
			continue
		out[u.key] = int(out.get(u.key, 0)) + 1
	return out

## Detach the sim's signals so a late step/event can never reach a torn-down
## battle. Safe to call more than once.
func _disconnect_sim() -> void:
	if sim == null:
		return
	if sim.fired.is_connected(_on_fired):
		sim.fired.disconnect(_on_fired)
	if sim.bullet_hit.is_connected(_on_bullet_hit):
		sim.bullet_hit.disconnect(_on_bullet_hit)
	if sim.wall_impact.is_connected(_on_wall_impact):
		sim.wall_impact.disconnect(_on_wall_impact)
	if sim.unit_died.is_connected(_on_unit_died):
		sim.unit_died.disconnect(_on_unit_died)

## Release everything the battle owns before the host frees it. Idempotent, and
## it never leaves the shared FX/Gore services frozen or the sim half-alive.
func close() -> void:
	if not _active and sim == null:
		return
	_active = false
	paused = false
	selected.clear()
	_wound_marks.clear()
	_step_t.clear()
	_trail_t.clear()
	_disconnect_sim()
	if sim != null:
		sim.clear()
	sim = null
	for id in views:
		var v = views[id]
		if is_instance_valid(v):
			v.queue_free()
	views.clear()
	if corpses != null and is_instance_valid(corpses):
		corpses.clear()
	if is_instance_valid(_ambience):
		_ambience.stop()
		_ambience.queue_free()
	_ambience = null
	# never leave shared effects frozen after leaving a paused battle
	FX.set_paused(false)
	Gore.set_paused(false)

## Safety net: if the battle node is ever freed without close(), detach the
## sim and drop its clock so nothing can step through a dead battle. Avoids
## touching autoloads here so it is safe during engine shutdown too.
func _exit_tree() -> void:
	_active = false
	_disconnect_sim()
	if sim != null:
		sim.clear()
		sim = null
	views.clear()
	selected.clear()

func _draw_select_rect() -> void:
	if _select_rect == null or not is_instance_valid(_select_rect) or not _select_rect.visible:
		return
	var r: Rect2 = _select_rect.get_meta("rect", Rect2())
	_select_rect.draw_rect(r, Color(0.35, 0.85, 1.0, 0.10), true)
	_select_rect.draw_rect(r, Color(0.45, 0.9, 1.0, 0.85), false, 1.5)

func _update_select_rect(pos: Vector2) -> void:
	var r = Rect2(_drag_start.min(pos), (pos - _drag_start).abs())
	_select_rect.set_meta("rect", r)
	_select_rect.visible = r.size.length() > 7.0
	_select_rect.queue_redraw()

## Test-only: place the tactical camera exactly.
func debug_camera(focus: Vector3, dist: float, pitch: float, yaw := 0.0) -> void:
	debug_focus = focus
	_focus = focus
	_focus_target = focus
	_dist = dist
	_dist_target = dist
	_pitch = pitch
	_pitch_target = pitch
	_yaw = yaw
	_yaw_target = yaw
	_update_camera(true)

## Test-only: advance the battle without waiting in real time.
func debug_simulate(seconds: float) -> void:
	if sim == null:
		return
	var steps = int(seconds / DT)
	for i in steps:
		sim.step(DT)
		fx.step(DT)
	_sync_views(true)
	_sync_views(false, 1.0)
	fx.sync(sim.bullets, 1.0, camera.global_transform.basis.orthonormalized())

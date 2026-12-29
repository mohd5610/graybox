extends RefCounted
## Everything bloody that belongs to one person.
##
## The skin: every body-part mesh is duplicated per person and blood is
## painted into its vertex colours (r = blood, g = wet, b = raw / wound), so it
## soaks around wounds, runs down the body with gravity, collects on whatever
## lies in a pool, and stays until the player cleans it. The skin goes pale
## with blood loss.
##
## The world: entry back-spatter and exit spray are real flying drops (Gore),
## pools grow under a lying wound with the volume it loses, a bloody body
## sliding or crawling smears the floor, bloody feet print, stumps and the
## neck pump arterial spurts with the heartbeat.

const SKIN_SHADER := """
shader_type spatial;
render_mode cull_back, diffuse_burley, specular_schlick_ggx;
uniform vec3 skin : source_color = vec3(0.8, 0.8, 0.8);
uniform float pale = 0.0;
uniform float soak = 0.0;
uniform float flash = 0.0;
void fragment() {
	float b = clamp(COLOR.r, 0.0, 1.0);
	float wet = clamp(COLOR.g, 0.0, 1.0);
	float raw = clamp(COLOR.b, 0.0, 1.0);
	vec3 s = mix(skin, vec3(dot(skin, vec3(0.3, 0.55, 0.15))) * vec3(0.92, 0.95, 1.0), pale * 0.75);
	s *= 1.0 - pale * 0.18;
	vec3 fresh = mix(vec3(0.42, 0.015, 0.025), vec3(0.2, 0.006, 0.012), smoothstep(0.4, 1.0, b));
	vec3 dry = mix(vec3(0.26, 0.06, 0.045), vec3(0.09, 0.02, 0.016), smoothstep(0.4, 1.0, b));
	vec3 blood = mix(dry, fresh, wet);
	float cover = smoothstep(0.04, 0.55, b);
	vec3 c = mix(s, blood, cover);
	// raw: torn flesh / wound core
	vec3 meat = mix(vec3(0.34, 0.035, 0.04), vec3(0.06, 0.004, 0.006), smoothstep(0.5, 1.0, raw));
	c = mix(c, meat, smoothstep(0.05, 0.6, raw));
	// hit flash: the whole body pulses bright warm white for ~0.1 s
	float fl = clamp(flash, 0.0, 1.0);
	c = mix(c, vec3(1.0, 0.92, 0.7), fl * 0.9);
	EMISSION = vec3(1.0, 0.82, 0.5) * fl * 1.1;
	ALBEDO = c;
	float gloss = max(cover * wet, smoothstep(0.1, 0.7, raw));
	ROUGHNESS = mix(0.62, 0.1, gloss);
	SPECULAR = mix(0.35, 0.8, gloss);
}
"""

static var _shader: Shader
static var _cap_mat: StandardMaterial3D
static var _bone_mat: StandardMaterial3D
static var _dark_cap_mat: StandardMaterial3D
static var _fat_mat: StandardMaterial3D
static var _cap_sphere: SphereMesh
static var _cap_lobe: SphereMesh
static var _cap_bone: CylinderMesh

var p                         # the Person
var gore                      # the Gore autoload (may be null in odd scenes)
var mat: ShaderMaterial
var _mesh: Dictionary = {}    # part -> {mi, mesh, arrays, verts, cols, dirty}
var _rids: Array = []
var _t := 0.0
var _commit_t := 0.0
var _pools: Dictionary = {}   # bleed id -> {h, pos, vol}
var _smear: Dictionary = {}   # part -> {last, d}
var _soak_t := 0.0
var _feet := {"l": {"blood": 0.0, "moving": false, "last": Vector3.ZERO}, "r": {"blood": 0.0, "moving": false, "last": Vector3.ZERO}}
var _pulse_t := 0.0
var _beat := 0.0
var _flash_t := 0.0
var _next_id := 1
var lost := 0.0               # blood fraction that ran out of this body (stats)

func _init(person) -> void:
	p = person
	gore = p.get_node_or_null("/root/Gore")
	if _shader == null:
		_shader = Shader.new()
		_shader.code = SKIN_SHADER
		_cap_mat = StandardMaterial3D.new()
		_cap_mat.albedo_color = Color(0.3, 0.025, 0.03)
		_cap_mat.roughness = 0.15
		_cap_mat.metallic_specular = 0.8
		_bone_mat = StandardMaterial3D.new()
		_bone_mat.albedo_color = Color(0.88, 0.83, 0.74)
		_bone_mat.roughness = 0.55
		_dark_cap_mat = StandardMaterial3D.new()
		_dark_cap_mat.albedo_color = Color(0.17, 0.012, 0.016)
		_dark_cap_mat.roughness = 0.2
		_dark_cap_mat.metallic_specular = 0.75
		_fat_mat = StandardMaterial3D.new()
		_fat_mat.albedo_color = Color(0.82, 0.68, 0.45)
		_fat_mat.roughness = 0.45
		_cap_sphere = SphereMesh.new()
		_cap_sphere.radius = 0.04
		_cap_sphere.height = 0.05
		_cap_sphere.radial_segments = 10
		_cap_sphere.rings = 5
		_cap_lobe = SphereMesh.new()
		_cap_lobe.radius = 0.018
		_cap_lobe.height = 0.026
		_cap_lobe.radial_segments = 7
		_cap_lobe.rings = 4
		_cap_bone = CylinderMesh.new()
		_cap_bone.top_radius = 0.006
		_cap_bone.bottom_radius = 0.009
		_cap_bone.height = 0.052
		_cap_bone.radial_segments = 5

## Call once the parts exist. Takes over the skin material of every part.
func setup(skin_color: Color) -> void:
	mat = ShaderMaterial.new()
	mat.shader = _shader
	mat.set_shader_parameter("skin", Vector3(skin_color.r, skin_color.g, skin_color.b))
	for n in p.parts:
		var b: RigidBody3D = p.parts[n]
		_rids.append(b.get_rid())
		for c in b.get_children():
			if c is MeshInstance3D and c.mesh is ArrayMesh and c.material_override == p._skin_mat:
				var src: ArrayMesh = c.mesh
				var arr := src.surface_get_arrays(0)
				var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
				var cols := PackedColorArray()
				cols.resize(verts.size())
				cols.fill(Color(0, 0, 0, 1))
				arr[Mesh.ARRAY_COLOR] = cols
				var m := ArrayMesh.new()
				m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
				c.mesh = m
				c.material_override = mat
				_mesh[n] = {"mi": c, "mesh": m, "arrays": arr, "verts": verts, "cols": cols, "dirty": false,
					"nrm": arr[Mesh.ARRAY_NORMAL]}
				break

func body_rids() -> Array:
	return _rids

# ================================================================ skin paint

## Paint blood onto part `pname` around world point `wp`. `amount` 0..1 is
## added with a soft falloff over `radius` (m); `raw` paints torn flesh.
func paint(pname: String, wp: Vector3, radius: float, amount: float, raw := 0.0, wet := 1.0) -> void:
	if not _mesh.has(pname):
		return
	var e: Dictionary = _mesh[pname]
	var mi: MeshInstance3D = e.mi
	if not is_instance_valid(mi):
		return
	var inv := mi.global_transform.affine_inverse()
	var lp: Vector3 = inv * wp
	# radius in mesh space (the mesh is scaled by build / height)
	var sc := mi.global_transform.basis.get_scale()
	var lr := radius / maxf((sc.x + sc.y + sc.z) / 3.0, 0.01)
	var lr2 := lr * lr
	var verts: PackedVector3Array = e.verts
	var cols: PackedColorArray = e.cols
	var any := false
	for i in verts.size():
		var d2 := verts[i].distance_squared_to(lp)
		if d2 > lr2:
			continue
		var f := 1.0 - sqrt(d2) / lr
		f = f * f * (3.0 - 2.0 * f)
		var c := cols[i]
		c.r = minf(1.0, c.r + amount * f)
		c.g = maxf(c.g, wet * minf(1.0, f * 2.0))
		if raw > 0.0:
			c.b = minf(1.0, c.b + raw * f)
		cols[i] = c
		any = true
	if any:
		e.cols = cols
		e.dirty = true

## Blood running down from `wp` with gravity over the parts below it.
func streak(pname: String, wp: Vector3, length: float, amount: float, width := 0.03) -> void:
	var steps := int(clampf(length / 0.025, 1.0, 24.0))
	var step := length / float(steps)
	var cur := wp
	var side := Vector3(p.rng.randf_range(-1, 1), 0, p.rng.randf_range(-1, 1)).normalized() * 0.004
	for i in steps:
		cur += Vector3.DOWN * step + side * p.rng.randf_range(-1.0, 1.0)
		var a := amount * (1.0 - float(i) / float(steps) * 0.6)
		var hit := false
		for n in _near_parts(cur, pname):
			paint(n, cur, width, a)
			hit = true
		if not hit:
			# fell off the body: a drop
			if gore != null and i > 1:
				gore.spray(cur, Vector3.DOWN, 1, 0.08, 15.0, 0.9, p)
			break

func _near_parts(wp: Vector3, first: String) -> Array:
	# parts whose (scaled) bounds contain the point
	var out: Array = []
	for n in [first] + _mesh.keys():
		if out.has(n) or not _mesh.has(n) or p.part_detached.get(n, false) != p.part_detached.get(first, false):
			continue
		var mi: MeshInstance3D = _mesh[n].mi
		var lp: Vector3 = mi.global_transform.affine_inverse() * wp
		var ab: AABB = (_mesh[n].mesh as ArrayMesh).get_aabb().grow(0.01)
		if ab.has_point(lp):
			out.append(n)
		if out.size() >= 2:
			break
	return out

## Paint the lowest side of a part (lying in blood, soaking from below).
func paint_under(pname: String, amount: float) -> void:
	if not _mesh.has(pname):
		return
	var mi: MeshInstance3D = _mesh[pname].mi
	var ab: AABB = (_mesh[pname].mesh as ArrayMesh).get_aabb()
	var c: Vector3 = mi.global_transform * ab.get_center()
	var r := ab.size.length() * 0.5 * mi.global_transform.basis.get_scale().y
	paint(pname, c + Vector3.DOWN * r * 0.8, r * 0.9, amount)

func blood_on(pname: String) -> float:
	if not _mesh.has(pname):
		return 0.0
	var cols: PackedColorArray = _mesh[pname].cols
	var s := 0.0
	var step := maxi(1, cols.size() / 40)
	var k := 0
	for i in range(0, cols.size(), step):
		s += cols[i].r
		k += 1
	return s / maxf(float(k), 1.0)

## Fraction of the whole skin that is bloody (stats / tests).
func coverage() -> float:
	var tot := 0
	var red := 0
	for n in _mesh:
		var cols: PackedColorArray = _mesh[n].cols
		tot += cols.size()
		for c in cols:
			if c.r > 0.3:
				red += 1
	return float(red) / maxf(float(tot), 1.0)

# ================================================================ events

func _kind_for(pname: String) -> String:
	var b := pname.get_slice("_", 0)
	if b == "head":
		return "head"
	if b in ["torso", "pelvis"]:
		return "torso"
	if b in ["upperarm", "forearm", "hand", "thigh", "shin", "foot"]:
		return "limb"
	return "mix"

## Whole-body hit flash (retriggers per round, decays in tick).
func flash_hit() -> void:
	_flash_t = 0.11
	if mat != null:
		mat.set_shader_parameter("flash", 1.0)

## A round went in at `wp` along `dir`.
func on_hit(pname: String, wp: Vector3, dir: Vector3, dmg: float, part_size: float) -> void:
	var d := dir.normalized()
	var big := clampf(dmg / 60.0, 0.15, 2.0)
	# entry: a dark hole, a broad blotch with a darker core, and a run of blood
	paint(pname, wp, 0.055 + 0.04 * big, 1.0, 1.0)
	paint(pname, wp, 0.13 + 0.09 * big, 0.6)
	paint(pname, wp, 0.06 + 0.045 * big, 0.55)
	streak(pname, wp, 0.24 + 0.32 * big, 0.6)
	if gore == null:
		return
	# back-spatter toward the shooter plus a few heavy drops that read at range
	gore.spray(wp - d * 0.02, -d + Vector3(0, 0.25, 0), int(4 + 7 * big), 0.6, 35.0, 0.85, p)
	gore.spray(wp - d * 0.03, -d + Vector3(0, 0.5, 0), 3 + int(big * 3.0), 0.7, 42.0, 2.4, p)
	# exit: most rounds go through. A cone of blood and tissue sprays out the
	# far side and paints whatever is behind.
	var through := part_size * 0.9 + 0.03
	var xp := wp + d * through
	gore.spray(xp, d + Vector3(0, 0.08, 0), int(15 + 26 * big), 0.9 + 0.5 * big, 11.0 + 8.0 * big, 1.25, p)
	gore.spray(xp, d, int(8 + 13 * big), 1.45 + 0.5 * big, 8.0, 0.8, p)
	# big hero droplets out the far side
	gore.spray(xp, d + Vector3(0, 0.12, 0), 5 + int(big * 5.0), 1.0 + 0.45 * big, 20.0, 2.6, p)
	paint(pname, xp, 0.085 + 0.06 * big, 0.98, 0.95)
	paint(pname, xp, 0.15 + 0.08 * big, 0.5)
	streak(pname, xp, 0.26 + 0.26 * big, 0.62)
	if dmg >= 26.0 or pname == "head":
		gore.mist(xp, d, int(14 + 16 * big), 1.0 + 0.55 * big)
	if dmg >= 50.0:
		gore.gibs(xp, d, int(1 + big * 2.0), 3.2, true, _kind_for(pname))

## Shotgun / grenade fragment: a ragged wound, no clean exit.
func on_tear(pname: String, wp: Vector3, dir: Vector3, dmg: float) -> void:
	var big := clampf(dmg / 50.0, 0.2, 2.5)
	paint(pname, wp, 0.055 + 0.045 * big, 1.0, 1.0)
	paint(pname, wp, 0.15 + 0.07 * big, 0.65)
	streak(pname, wp, 0.28, 0.55)
	if gore != null:
		gore.spray(wp, dir + Vector3(0, 0.3, 0), int(12 + 17 * big), 0.95 + 0.45 * big, 45.0, 1.15, p)
		gore.spray(wp, dir, int(6 + 9 * big), 1.3 + 0.4 * big, 18.0, 0.9, p)
		if big > 0.7:
			gore.mist(wp, dir, 16, 1.05)
		if big > 1.25:
			gore.gibs(wp, dir, int(2 + big * 1.5), 3.2, true, _kind_for(pname))

## A part was blown off / destroyed.
func on_destroyed(pname: String, wp: Vector3, dir: Vector3, dmg: float) -> void:
	if gore == null:
		return
	var d := dir.normalized()
	match pname:
		"head":
			gore.mist(wp, d, 50, 2.0)
			gore.spray(wp, d + Vector3(0, 0.25, 0), 100, 1.6, 55.0, 1.35, p)
			gore.spray(wp, Vector3.UP, 44, 1.0, 70.0, 1.05, p)
			gore.spray(wp, d + Vector3(0, 0.1, 0), 40, 1.9, 30.0, 1.0, p)
			gore.gibs(wp, d, 16, 4.8, true, "head")
			paint("torso", wp, 0.26, 0.85, 0.8)
		"torso", "pelvis":
			gore.mist(wp, d, 44, 1.8)
			gore.spray(wp, d + Vector3(0, 0.4, 0), 110, 1.4, 70.0, 1.35, p)
			gore.spray(wp, Vector3.UP, 46, 1.0, 65.0, 1.1, p)
			gore.gibs(wp, d, 20, 4.3, true, "torso")
			paint(pname, wp, 0.3, 1.0, 1.0)
			if pname == "pelvis":
				paint("torso", wp, 0.24, 0.8, 0.75)
		_:
			gore.mist(wp, d, 24, 1.2)
			gore.spray(wp, d + Vector3.UP * 0.5, 52, 1.25, 60.0, 1.25, p)
			gore.spray(wp, d, 20, 1.55, 24.0, 1.0, p)
			gore.gibs(wp, d, 7, 3.2, true, "limb")

## A limb came off at the joint between `parent` and `child`: raw ends,
## ragged meat caps with bone shards, and an arterial bleed on the stump.
func on_sever(parent: String, child: String, pivot_world: Vector3) -> void:
	for n in [parent, child]:
		if not p.parts.has(n):
			continue
		paint(n, pivot_world, 0.08, 1.0, 1.0)
		paint(n, pivot_world, 0.18, 0.75)
		_add_cap(n, pivot_world)
	if gore != null and p.parts.has(child):
		var d: Vector3 = (p.parts[child] as RigidBody3D).global_position - pivot_world
		if d.length() < 0.01:
			d = Vector3.UP
		d = d.normalized()
		gore.spray(pivot_world, d, 14, 1.0, 55.0, 1.15, p)
		gore.mist(pivot_world, d, 8, 0.9)
		gore.gibs(pivot_world, d, 3, 2.8, true, "limb")

func _add_cap(pname: String, wp: Vector3) -> void:
	var b: RigidBody3D = p.parts[pname]
	if not p.parts.has(pname) or b == null:
		return
	var to_c := b.global_position - wp
	var into := to_c.normalized() if to_c.length() > 0.01 else Vector3.UP
	var up := Vector3.UP if absf(into.y) < 0.9 else Vector3.RIGHT
	var xa := up.cross(into).normalized()
	var za := into.cross(xa).normalized()
	var root := Node3D.new()
	root.name = "StumpCap"
	b.add_child(root)
	root.global_transform = Transform3D(Basis(xa, into, za), wp)
	# main plug of raw meat
	var mi := MeshInstance3D.new()
	mi.mesh = _cap_sphere
	mi.material_override = _cap_mat
	mi.scale = Vector3(1.25, 0.8, 1.15)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(mi)
	# ragged lobes around the rim
	for i in 7:
		var a: float = float(i) / 7.0 * TAU + p.rng.randf_range(-0.3, 0.3)
		var rr: float = p.rng.randf_range(0.018, 0.034)
		var lobe := MeshInstance3D.new()
		lobe.mesh = _cap_lobe
		lobe.material_override = _dark_cap_mat if i % 3 == 0 else _cap_mat
		var sc: float = p.rng.randf_range(0.7, 1.35)
		lobe.scale = Vector3(sc, sc * p.rng.randf_range(0.8, 1.5), sc)
		lobe.position = Vector3(cos(a) * rr, p.rng.randf_range(-0.022, 0.012), sin(a) * rr)
		lobe.rotation = Vector3(p.rng.randf_range(-0.4, 0.4), a, p.rng.randf_range(-0.4, 0.4))
		lobe.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(lobe)
	# a little fat showing in the meat
	for i in 3:
		var a: float = p.rng.randf() * TAU
		var fl := MeshInstance3D.new()
		fl.mesh = _cap_lobe
		fl.material_override = _fat_mat
		fl.scale = Vector3.ONE * p.rng.randf_range(0.28, 0.42)
		fl.position = Vector3(cos(a) * 0.026, p.rng.randf_range(-0.012, 0.006), sin(a) * 0.026)
		fl.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(fl)
	# bone shards poking out of the meat
	var shards := 3 if pname in ["upperarm_l", "upperarm_r", "thigh_l", "thigh_r"] else 2
	for i in shards:
		var bone := MeshInstance3D.new()
		bone.mesh = _cap_bone
		bone.material_override = _bone_mat
		var bl: float = p.rng.randf_range(0.8, 1.45)
		bone.scale = Vector3(p.rng.randf_range(0.7, 1.15), bl, p.rng.randf_range(0.7, 1.15))
		var a: float = float(i) / float(shards) * TAU + p.rng.randf_range(-0.5, 0.5)
		bone.position = Vector3(cos(a) * 0.013, -0.012 * bl, sin(a) * 0.013)
		bone.rotation = Vector3(p.rng.randf_range(-0.45, 0.45), a, p.rng.randf_range(-0.45, 0.45))
		bone.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(bone)

## Something bloody (another person's drop) landed on this body.
func add_stain(pname: String, wp: Vector3, size: float) -> void:
	paint(pname, wp, size * 1.4, 0.55)

# ================================================================ per tick

## bleeds: the person's _bleeds list. total: blood/s.
func tick(dt: float, bleeds: Array, total: float) -> void:
	_t += dt
	_pulse(dt, bleeds)
	_bleeding(dt, bleeds, total)
	_contact(dt)
	_footprints()
	_commit_t -= dt
	if _commit_t <= 0.0:
		_commit_t = 0.06
		commit()
	if _flash_t > 0.0:
		_flash_t = maxf(0.0, _flash_t - dt)
		if mat != null:
			mat.set_shader_parameter("flash", clampf(_flash_t / 0.11, 0.0, 1.0))
	if mat != null:
		mat.set_shader_parameter("pale", clampf((1.0 - float(p.blood)) / 0.6, 0.0, 1.0))

func commit() -> void:
	for n in _mesh:
		var e: Dictionary = _mesh[n]
		if not e.dirty:
			continue
		e.dirty = false
		var m: ArrayMesh = e.mesh
		var arr: Array = e.arrays
		arr[Mesh.ARRAY_COLOR] = e.cols
		m.clear_surfaces()
		m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)

## Wash the painted blood off the skin (the sandbox clean-blood action).
## Wounds and torn flesh stay; the next bleed starts fresh pools.
func clean_blood() -> void:
	for n in _mesh:
		var e: Dictionary = _mesh[n]
		var cols: PackedColorArray = e.cols
		var ch := false
		for i in cols.size():
			var c := cols[i]
			if c.r > 0.0 or c.g > 0.0:
				c.r = 0.0
				c.g = 0.0
				cols[i] = c
				ch = true
		if ch:
			e.cols = cols
			e.dirty = true
	_pools.clear()
	commit()

func _wpos(b: Dictionary) -> Vector3:
	var wb: RigidBody3D = p.parts[b.part]
	return wb.global_transform * (b.local as Vector3)

## Arterial bleeds pump with the heartbeat (they stop a few beats after death).
func _pulse(dt: float, bleeds: Array) -> void:
	if gore == null:
		return
	var hr := 1.25 + clampf(1.0 - float(p.blood), 0.0, 0.7) * 2.2   # beats/s: shock speeds the heart
	if p.dead:
		hr = 0.9
	_beat += dt * hr
	if _beat < 1.0:
		return
	_beat -= 1.0
	for b in bleeds:
		if not b.get("artery", false):
			continue
		if p.dead:
			b.pumps = int(b.get("pumps", 6)) - 1
			if int(b.pumps) <= 0:
				continue
		var wb: RigidBody3D = p.parts[b.part]
		var wp := _wpos(b)
		var out: Vector3 = wb.global_transform.basis * (b.get("out", Vector3.UP) as Vector3)
		var s := clampf(float(b.rate) / 0.02, 0.15, 1.2) * (0.6 if p.dead else 1.0)
		var o := out.normalized() if out.length() > 0.01 else Vector3.UP
		gore.spurt(wp, o + Vector3(0, 0.15, 0), s, p)
		gore.spurt(wp, o + Vector3(p.rng.randf_range(-0.25, 0.25), 0.05, p.rng.randf_range(-0.25, 0.25)), s * 0.55, p)
		paint(b.part, wp, 0.08, 0.35)

func _bleeding(dt: float, bleeds: Array, total: float) -> void:
	if bleeds.is_empty() or gore == null:
		return
	lost += total * dt
	var pel: RigidBody3D = p.parts["pelvis"]
	var moving: float = pel.linear_velocity.length() if not pel.freeze else 0.0
	if not p.ragdoll and p.loco != null:
		moving = (p.loco.com_v as Vector3).length()
	for b in bleeds:
		if not b.has("id"):
			b.id = _next_id
			_next_id += 1
			b.drip = 0.0
			b.soak = 0.0
		var rate := float(b.rate)
		var wp := _wpos(b)
		var gl := clampi(int(gore.level), 0, 3)
		# drops fall from the wound (more when it's a heavy bleed)
		b.drip = float(b.drip) - dt
		if float(b.drip) <= 0.0:
			b.drip = clampf(0.0036 / maxf(rate, 0.0002), 0.04, 1.0) * p.rng.randf_range(0.6, 1.4)
			var vel := Vector3.ZERO
			if not pel.freeze:
				vel = (p.parts[b.part] as RigidBody3D).linear_velocity
			gore.spray(wp, Vector3.DOWN + vel * 0.15, p.rng.randi_range(2, 3 + int(rate * 260.0)), 0.12 + vel.length() * 0.05, 25.0, 1.2 + 0.08 * float(gl), p)
		# the wound keeps soaking the skin and runs down
		b.soak = float(b.soak) - dt
		if float(b.soak) <= 0.0:
			b.soak = 0.28
			paint(b.part, wp, 0.055 + minf(rate * 6.5, 0.09), 0.3)
			if not p.ragdoll:
				streak(b.part, wp, 0.17 + minf(rate * 28.0, 0.5), 0.4)
		# a pool grows under a wound that is near the floor and still
		if p.ragdoll and moving < 0.35 and rate > 0.0002:
			var fy: float = gore.floor_y_at(wp)
			if not is_nan(fy) and wp.y - fy < 0.4:
				var fp := Vector3(wp.x, fy, wp.z)
				var pl = _pools.get(b.id)
				if pl == null or not gore.pool_valid(pl.h) or (pl.pos as Vector3).distance_to(fp) > 0.35:
					pl = {"h": gore.start_pool(fp, Vector3.UP, 0.18 + 0.03 * float(gl)), "pos": fp, "vol": 0.0, "t": 0.0}
					_pools[b.id] = pl
				pl.vol = float(pl.vol) + rate * dt
				pl.t = float(pl.t) - dt
				if float(pl.t) <= 0.0:
					pl.t = 0.4
					var sz := clampf(0.2 + 2.9 * sqrt(float(pl.vol)), 0.2, 2.1 + 0.35 * float(gl))
					gore.grow_pool(pl.h, sz, 1.0)

## Parts touching the floor: smear when sliding / crawling, soak when lying
## in blood, bloody hands from clutching wounds.
func _contact(dt: float) -> void:
	if gore == null:
		return
	_soak_t -= dt
	var soak_now := _soak_t <= 0.0
	if soak_now:
		_soak_t = 0.5
	if p.anim != null and not p.ragdoll:
		for arm in ["arm_l", "arm_r"]:
			if float(p.anim._clutch_w.get(arm, 0.0)) > 0.6 and soak_now:
				var s: String = arm.get_slice("_", 1)
				if p.parts.has("hand_" + s) and not p.part_detached["hand_" + s]:
					paint("hand_" + s, (p.parts["hand_" + s] as RigidBody3D).global_position, 0.07, 0.3)
	if not p.ragdoll and p.state != "getup":
		return
	for n in ["torso", "pelvis", "head", "thigh_l", "thigh_r", "upperarm_l", "upperarm_r", "forearm_l", "forearm_r", "hand_l", "hand_r"]:
		if not p.parts.has(n) or p.part_detached.get(n, true):
			continue
		var b: RigidBody3D = p.parts[n]
		var pos := b.global_position
		var s = _smear.get(n)
		if s == null:
			s = {"last": pos, "d": 0.0}
			_smear[n] = s
		var mv: Vector3 = pos - (s.last as Vector3)
		mv.y = 0.0
		s.last = pos
		var fy: float = gore.floor_y_at(pos)
		if is_nan(fy) or pos.y - fy > 0.17:
			s.d = 0.0
			continue
		var here: float = gore.blood_at(pos, 0.1)
		if soak_now and here > 0.2:
			paint_under(n, 0.34 * here)
		var bl := blood_on(n)
		s.d = float(s.d) + mv.length()
		if float(s.d) > 0.075 and (bl > 0.22 or here > 0.28):
			var len := float(s.d)
			var dirv := mv.normalized() if mv.length() > 0.001 else Vector3.FORWARD
			var w := 0.14 if n in ["torso", "pelvis"] else 0.07
			gore.smear(pos - dirv * len * 0.5, dirv, w, len + 0.1, clampf(maxf(bl, here), 0.3, 0.95))
			s.d = 0.0

## A foot that stepped into blood leaves prints for a few steps.
func _footprints() -> void:
	if gore == null or p.ragdoll or p.dead:
		return
	for s in ["l", "r"]:
		var fn: String = "foot_" + s
		if not p.parts.has(fn) or p.part_detached.get(fn, true):
			continue
		var fb: RigidBody3D = p.parts[fn]
		var pos := fb.global_position
		var f: Dictionary = _feet[s]
		var mv: Vector3 = pos - (f.last as Vector3)
		f.last = pos
		var sp := mv.length() / maxf(p.get_physics_process_delta_time(), 0.001)
		if sp > 0.6:
			f.moving = true
			continue
		if not f.moving or sp > 0.15:
			continue
		f.moving = false
		# planted
		var fy: float = gore.floor_y_at(pos)
		if is_nan(fy) or pos.y - fy > 0.14:
			continue
		var here: float = gore.blood_at(pos, 0.08)
		if here > 0.25:
			f.blood = 1.0
			paint(fn, pos + Vector3.DOWN * 0.05, 0.12, 0.6)
		elif float(f.blood) > 0.05:
			var fwd: Vector3 = -fb.global_transform.basis.z
			gore.footprint(Vector3(pos.x, fy, pos.z), fwd, s, float(f.blood), 0.27 * float(p.height))
			f.blood = float(f.blood) * 0.78

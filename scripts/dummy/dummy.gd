extends Node3D
## GRAYBOX dummy: the 15-part jointed dummy (person).
##
## Helper systems live beside this script in scripts/dummy/:
##   joints.gd         anatomical Jolt joints       (DummyBodyJoints)
##   rig.gd            model layout and pivots      (DummyBodyRig)
##   voice.gd          voice bank                   (DummyVoiceBank)
##   reactions.gd      hit reaction plans           (DummyReactions)
##   animator.gd       standing pose / flinch / IK  (DummyBodyAnimator)
##   muscle_driver.gd  ragdoll muscle torques       (DummyMuscleDriver)
##   locomotion.gd     balance / stepping / walking (DummyLocomotion)
##   getup.gd          get-up motion                (DummyGetupMotion)
##   audio.gd          body audio                   (DummyBodyAudio)
##   ai.gd             hearing / flee / cover       (DummyAI)
##   injury.gd         injury decision layer        (DummyInjuryBehavior)
##   person_gore.gd    per-body blood               (DummyPersonGore)
##
## Motion is split in two phases:
##  - standing (kinematic): animator.gd poses the body every physics tick:
##    relaxed stance, breathing and sway, flinch tracks, impact springs on
##    the struck chain, attention toward the shooter, wound holding and
##    limping, with leg IK keeping the feet planted
##  - on the floor (physics): Jolt ragdoll with anatomical joint limits
##    (hinge knees and elbows) and muscle_driver.gd muscles: a knocked-down
##    person braces the fall with arms and tucks the head; on death the
##    muscle tone drains and the body crumples under gravity
## A survivor rolls into a get-up animation (getup.gd) right where it lies.
##
## The meshes and joint pivots come from res://assets/rthro/model.json (baked
## from assets/rthro/T-Pose.fbx by tools/bake_rthro.gd).

# ============================================================ person
var _fx_cache: Node = null

## FX autoload looked up at call time so the script also runs under `-s` tool mode.
func _fx() -> Node:
	if _fx_cache == null:
		var ml := Engine.get_main_loop()
		if ml is SceneTree:
			_fx_cache = ml.root.get_node_or_null("FX")
	return _fx_cache

## A gray humanoid built from jointed rigid bodies (Roblox-style Rthro dummy model).
##
## Every body part has its own health. Hits spray blood, leave wounds and
## make the dummy react. Destroyed limbs snap off; vital parts (head, torso,
## pelvis) kill.
##
## Motion is split in two phases:
##  - standing (kinematic): BodyAnimator poses the body every physics tick:
##    relaxed stance, breathing and sway, flinch tracks, impact springs on
##    the struck chain, attention toward the shooter, wound holding and
##    limping, with leg IK keeping the feet planted
##  - on the floor (physics): Jolt ragdoll with anatomical joint limits
##    (hinge knees and elbows) and MuscleDriver muscles: a knocked-down
##    person braces the fall with arms and tucks the head; on death the
##    muscle tone drains and the body crumples under gravity
## A survivor rolls into a get-up animation (GetupMotion) right where it lies.
##
## The meshes and joint pivots come from res://assets/rthro/model.json (baked
## from assets/rthro/T-Pose.fbx by tools/bake_rthro.gd).

signal died(person)
signal gore_event(text: String, sub: String)   # kill feed lines for the HUD

const Rig := preload("res://scripts/dummy/rig.gd")
const Joints := preload("res://scripts/dummy/joints.gd")
const Reactions := preload("res://scripts/dummy/reactions.gd")
const PersonGore := preload("res://scripts/dummy/person_gore.gd")
const Animator := preload("res://scripts/dummy/animator.gd")
const Muscles := preload("res://scripts/dummy/muscle_driver.gd")
const Getup := preload("res://scripts/dummy/getup.gd")
const Locomotion := preload("res://scripts/dummy/locomotion.gd")
const BodyAudio := preload("res://scripts/dummy/audio.gd")
const AI := preload("res://scripts/dummy/ai.gd")
const Barks := preload("res://scripts/dummy/barks.gd")
const Xray := preload("res://scripts/dummy/xray.gd")

const SKIN_COLOR := Color(0.5, 0.51, 0.54)
const SKIN_DARK := Color(0.36, 0.37, 0.4)
const MODEL_JSON := "res://assets/rthro/model.json"
const PARTS_DIR := "res://assets/rthro/parts/"

# Gameplay template per part type; geometry (pos, size, pivot) comes from the model.
const PART_TEMPLATE := {
	"pelvis": {"hp": 110.0, "mass": 10.0, "parent": "", "vital": true, "shape": "box"},
	"torso": {"hp": 150.0, "mass": 22.0, "parent": "pelvis", "vital": true, "shape": "box"},
	"head": {"hp": 55.0, "mass": 4.2, "parent": "torso", "vital": true, "shape": "box"},
	"upperarm": {"hp": 50.0, "mass": 2.4, "parent": "torso", "vital": false, "shape": "capsule"},
	"forearm": {"hp": 42.0, "mass": 1.6, "parent": "upperarm", "vital": false, "shape": "capsule"},
	"hand": {"hp": 26.0, "mass": 0.6, "parent": "forearm", "vital": false, "shape": "box"},
	"thigh": {"hp": 72.0, "mass": 7.0, "parent": "pelvis", "vital": false, "shape": "capsule"},
	"shin": {"hp": 56.0, "mass": 4.0, "parent": "thigh", "vital": false, "shape": "capsule"},
	"foot": {"hp": 36.0, "mass": 1.1, "parent": "shin", "vital": false, "shape": "box"},
}

const NAMES := ["Mateo", "Emil", "Jonas", "Otto", "Rob", "Dario", "Felix", "Hugo", "Ivan", "Kai",
	"Luca", "Milo", "Nico", "Oskar", "Pavel", "Rudi", "Sami", "Theo", "Viktor", "Yuri"]

# Knockdown rules (damage after the part multiplier; one AKM round = 30 base)
const LEG_KNOCK_ACCUM := 50.0      # damage to one leg within the decay window
const LEG_KNOCK_HITS := 2          # or this many leg hits in a short time
const PELVIS_KNOCK_ACCUM := 45.0
const TORSO_KNOCK_ACCUM := 66.0    # two quick torso hits
const RECENT_DECAY := 14.0         # accumulated damage fades at this rate per second
const LEG_HIT_WINDOW := 2.5        # seconds in which leg hits count together
const DOWN_GETUP_DELAY := 2.2      # minimum seconds on the floor before getting up
const DOWN_SETTLE_SPEED := 0.35    # m/s: body counts as resting below this
const DOWN_FORCE_GETUP := 6.0      # get up even if still sliding after this long
const BRACE_TIME := 1.1            # seconds of protective reflexes while falling
const IMPACT_MIN_SPEED := 2.0      # m/s at which a body slam makes a sound
const IMPACT_SPLAT_SPEED := 3.0    # m/s for torso/head/pelvis to splat blood
const BULLET_IMPULSE := 5.6        # N*s, momentum of a 7.62x39 round (7.9 g at 715 m/s)

static var _wound_mats: Array = []      # one material per hole variant
static var _wound_mesh: QuadMesh
static var _crater_mesh: ArrayMesh
static var _crater_mat: StandardMaterial3D
static var _chip_sphere: SphereMesh
static var _chip_bone: CylinderMesh
static var _chip_bone_mat: StandardMaterial3D
static var _chip_fat_mat: StandardMaterial3D
# every body carries a bounded number of holes; the oldest is recycled so a
# long fight cannot keep growing the scene
const MAX_WOUNDS := 64
const WOUND_VARIANTS := 6
var _wounds: Array = []
var _cavities: Array = []               # wound sites that dig deeper on repeat hits
static var _model: Dictionary = {}
static var _part_meshes: Dictionary = {}
static var _body_mat: PhysicsMaterial

var part_defs: Dictionary = {}
var parts: Dictionary = {}          # name -> RigidBody3D
var part_hp: Dictionary = {}        # name -> float
var part_destroyed: Dictionary = {} # name -> bool
var part_detached: Dictionary = {}  # name -> bool
var children_of: Dictionary = {}    # name -> Array[String]
var joints: Dictionary = {}         # child name -> Joint3D (HingeJoint3D / Generic6DOFJoint3D)
var ragdoll := false                # parts are simulated (floor phases)
var dead := false
var state := "idle"                 # idle | stagger | down | getup | dead
var can_get_up := true              # false once a leg is missing below the knee
var anim                            # BodyAnimator
var rig                             # BodyRig
var muscles                         # MuscleDriver
var getup                           # GetupMotion
var loco                            # Locomotion (balance, stepping, walking)
var _loco_xf = null                 # node transform last written by the locomotion

var _skin_mat: StandardMaterial3D
var gfx                             # PersonGore: skin blood, spray, pools, smears
var audio                           # BodyAudio: voice, breathing, footsteps
var _recent_dmg := 0.0              # torso
var _pelvis_dmg := 0.0
var _leg_dmg := {"l": 0.0, "r": 0.0}
var _leg_hits := {"l": [], "r": []}
var _clock := 0.0
var _last_speed: Dictionary = {}
var _impact_cd := 0.0
var _prev_xf: Dictionary = {}       # kinematic transforms of the previous tick (global)
var _cur_xf: Dictionary = {}
var pose_hold: Dictionary = {}       # frozen person-space pose while state == "hold"
var _phys_t := 0.0                  # time since the body went physical
var _rest_t := 0.0                  # time the body has been at rest on the floor
var _buckle := ""                   # leg that gave way
var _last_blast_ms := -100000
var death_reason := ""
var _death_kind := ""               # "head" | "body"
var _temp_exceptions: Array = []    # [a, b] part-name pairs overlapping when going physical
var _temp_check := 0.0

# --- who this person is (configure() before add_child; defaults = the stock dummy)
var height := 1.0                   # 0.92 .. 1.08 of the model
var build := 1.0                    # 0.88 (light) .. 1.15 (heavy): width, depth and mass
var personality := "normal"         # normal | tough | panicky
var traits := {"push": 1.0, "knock": 1.0, "kneel": 0.6, "flee": 1.0, "bleed": 1.0, "getup": 1.0, "pain": 1.0}
var rng := RandomNumberGenerator.new()
var ai_enabled := false             # wander / flee brain (AI)
var tint := Color(0, 0, 0, 0)       # alpha > 0 overrides the skin color (team tint)
var ai                              # AI or null
var bleed_mult := 1.0               # 0 = wounds don't bleed out (motion benches)
var floor_acts := true              # false = on the floor always just get up (motion benches)
var person_name := "Dummy"
var anatomy: Dictionary = {}        # damaged region -> accumulated damage (readout / x-ray)
var wound_count := 0                # rounds that landed on this body (vitals card)
var out_cold := false               # knocked out but alive: lying limp, revivable
var _out_cold_t := 0.0
var _face_t := 0.0
var _face_eyes: Array = []
var _face_brows: Array = []
var _face_mouth: MeshInstance3D
var _face_mat: StandardMaterial3D
var barks = null                    # floating speech bubbles / hit-zone callouts (lazy)
var _xray = null                    # cyan organ overlay (lazy, only while scanned)
var _xray_on := false

# --- blood
const BLEED_RATE := {"torso": 0.010, "pelvis": 0.009, "head": 0.006, "thigh": 0.008, "shin": 0.004,
	"foot": 0.002, "upperarm": 0.004, "forearm": 0.003, "hand": 0.002}
const BLOOD_WEAK := 0.8             # below: weaker, sways, slower
const BLOOD_KNEEL := 0.6            # below: can't stay standing / get-ups fail
const BLOOD_COLLAPSE := 0.45        # below: can't hold even a kneel
const BLOOD_DEATH := 0.3            # below: dead
var blood := 1.0                    # fraction of blood volume left
var _bleeds: Array = []             # [{part, local, rate, tau}]
var _drip_t := 0.0
var _trail_d := 0.0
var _trail_last := Vector3.ZERO
var _sway_t := 0.6

# --- kinematic floor motions (getup / kneel / crawl) and floor behaviour
var _floor_kind := ""               # "getup" | "kneel" | "kneel_hold" | "crawl" while state == "getup"
var _kneel_side := "l"
var _getup_fail_at := -1.0          # a get-up attempt that gives out at this time (weak)
var _getup_tries := 0
var _floor_t := 0.0                 # extra wait before the first floor action
var _writhe_in := 0.0               # 0..1 fade of the writhing pose (only when lying)
var _roll_t := 0.0                  # > 0 while rolling over on the floor
var _roll_sgn := 1.0                # +1 rolls onto the right side (left side lifts)
var _roll_goal := "side"            # "side" | "front"
var _floor_next := -1.0             # _phys_t of the next floor action (-1 = first not done)
var _writhe_side := 1.0
var _kneel_cd := 0.0
var _hit_impulse := 1.0
var _kneel_t := 0.0                 # time spent kneeling (blood loss)
var _blood_kneeled := false
var _impact_t := -1.0                # time since the falling body met the floor (-1 = not yet)
var _fall_dir_keep := Vector3.ZERO

func _init() -> void:
	rng.seed = randi()
	_build_defs()

## Give this person a body and a temperament. Call before add_child().
## h / b < 0 pick at random from the seed; pers "" picks at random.
func configure(seed_: int, h := -1.0, b := -1.0, pers := "") -> void:
	rng.seed = seed_
	height = h if h > 0.0 else rng.randf_range(0.92, 1.08)
	build = b if b > 0.0 else rng.randf_range(0.88, 1.15)
	if pers == "":
		pers = ["normal", "normal", "tough", "panicky"][rng.randi() % 4]
	personality = pers
	person_name = NAMES[rng.randi() % NAMES.size()]
	match personality:
		"tough":
			traits = {"push": 0.75, "knock": 1.3, "kneel": 0.85, "flee": 0.45, "bleed": 0.85, "getup": 0.75, "pain": 0.7}
		"panicky":
			traits = {"push": 1.2, "knock": 0.85, "kneel": 0.35, "flee": 1.8, "bleed": 1.0, "getup": 1.25, "pain": 1.35}
		_:
			traits = {"push": 1.0, "knock": 1.0, "kneel": 0.6, "flee": 1.0, "bleed": 1.0, "getup": 1.0, "pain": 1.0}
	# heavier people are harder to shove
	traits.push = float(traits.push) / clampf(build, 0.8, 1.3)
	_build_defs()

## Part layout for a body of height h and build b. Static so the ambient
## crowd can pose the same rig without building a dummy.
static func build_part_defs(h: float, b: float) -> Dictionary:
	if _model.is_empty():
		var f := FileAccess.open(MODEL_JSON, FileAccess.READ)
		if f != null:
			var parsed = JSON.parse_string(f.get_as_text())
			if parsed is Dictionary:
				_model = parsed
	if _part_meshes.is_empty():
		for pname in _model.get("parts", {}):
			var res_path: String = PARTS_DIR + pname + ".res"
			if ResourceLoader.exists(res_path):
				_part_meshes[pname] = load(res_path)

	var parts_json: Dictionary = _model.get("parts", {})
	var joints_json: Dictionary = _model.get("joints", {})
	var names: Array = ["pelvis", "torso", "head"]
	for base in ["upperarm", "forearm", "hand", "thigh", "shin", "foot"]:
		for side in ["l", "r"]:
			names.append(base + "_" + side)
	var d := {}
	for pname in names:
		if not parts_json.has(pname):
			push_error("person: model.json is missing part " + pname)
			continue
		var base: String = pname.get_slice("_", 0)
		var t: Dictionary = PART_TEMPLATE[base]
		var pj: Dictionary = parts_json[pname]
		var sc := Vector3(b, h, b)
		var size := Vector3(pj.size[0], pj.size[1], pj.size[2]) * sc
		var parent: String = t.parent
		if parent in ["upperarm", "forearm", "thigh", "shin"]:
			parent = parent + "_" + pname.get_slice("_", 1)
		var def := {
			"hp": t.hp, "mass": float(t.mass) * h * b * b, "vital": t.vital,
			"shape": t.shape, "parent": parent, "size": size,
			"pos": Vector3(pj.pos[0], pj.pos[1], pj.pos[2]) * sc,
		}
		if t.shape == "capsule":
			var r := minf(size.x, size.z) * 0.46
			def["radius"] = r
			def["height"] = maxf(size.y * 0.96, r * 2.0 + 0.01)
		var pv: Array = joints_json.get(pname, [0.0, 0.0, 0.0])
		def["pivot"] = Vector3.ZERO if pname == "pelvis" else Vector3(pv[0], pv[1], pv[2]) * sc
		d[pname] = def
	return d

func _build_defs() -> void:
	part_defs = build_part_defs(height, build)

func _ready() -> void:
	add_to_group("people")
	_skin_mat = StandardMaterial3D.new()
	var shade := rng.randf_range(-0.07, 0.07)
	var base := SKIN_COLOR if tint.a <= 0.0 else Color(tint.r, tint.g, tint.b)
	_skin_mat.albedo_color = Color(base.r + shade, base.g + shade, base.b + shade * 0.8)
	_skin_mat.roughness = 0.62
	_skin_mat.metallic_specular = 0.35
	if _wound_mats.is_empty():
		_wound_mesh = QuadMesh.new()
		_wound_mesh.size = Vector2.ONE
		# six different tears so a body full of holes does not look stamped
		for v in WOUND_VARIANTS:
			var m := StandardMaterial3D.new()
			m.albedo_texture = _make_wound_texture(v)
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			m.cull_mode = BaseMaterial3D.CULL_DISABLED
			m.roughness = 0.42
			m.metallic_specular = 0.55
			_wound_mats.append(m)
		_build_crater_res()

	for pname in part_defs:
		parts[pname] = _make_part(pname, part_defs[pname])
		part_hp[pname] = float(part_defs[pname].hp)
		part_destroyed[pname] = false
		part_detached[pname] = false

	children_of.clear()
	for pname in part_defs:
		var parent: String = part_defs[pname].parent
		if parent != "":
			if not children_of.has(parent):
				children_of[parent] = []
			children_of[parent].append(pname)

	# Jointed neighbours never collide (the joints exclude them); every other
	# pair does, so limbs can't sink through the body when it lands on them.
	for pname in part_defs:
		var def: Dictionary = part_defs[pname]
		if def.parent != "":
			joints[pname] = Joints.make(self, parts[pname], parts[def.parent], pname, def.pivot)

	# face so you can tell where the head is facing and how it feels (front = -Z)
	if parts.has("head"):
		_build_face(parts["head"], part_defs["head"].size)

	gfx = PersonGore.new(self)
	gfx.setup(_skin_mat.albedo_color)

	anim = Animator.new(part_defs)
	rig = anim.rig
	anim.missing = {}
	muscles = Muscles.new(rig, parts, part_detached, part_defs)
	getup = Getup.new(rig)
	getup.sc = height
	loco = Locomotion.new(rig, height)
	# everyone stands and walks a little differently
	loco.vary(rng)
	# blood on the floor takes the feet away; the steps are heard
	loco.grip_at = _ground_grip
	loco.on_step = _on_step
	loco.on_slip = _on_slip
	audio = BodyAudio.new(self)
	audio.attach()
	if ai_enabled:
		_enable_ai()
	# start in the animated stance right away (no pop on the first frame)
	_apply_pose(anim.update(0.0), true)

func _make_dark_mat() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = SKIN_DARK
	m.roughness = 0.7
	return m

## Simple dark box face on the front of the head (two eyes, brows, mouth).
## The state is posed by _set_face: neutral / hurt / out / dead.
func _build_face(head: RigidBody3D, hsize: Vector3) -> void:
	_face_mat = StandardMaterial3D.new()
	_face_mat.albedo_color = Color(0.065, 0.07, 0.08)
	_face_mat.roughness = 0.55
	var zf := -hsize.z * 0.48
	_face_eyes = []
	_face_brows = []
	for s in [-1.0, 1.0]:
		var eye := MeshInstance3D.new()
		var em := BoxMesh.new()
		em.size = Vector3(hsize.x * 0.17, hsize.y * 0.075, 0.02)
		eye.mesh = em
		eye.material_override = _face_mat
		eye.position = Vector3(s * hsize.x * 0.22, hsize.y * 0.07, zf)
		eye.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		head.add_child(eye)
		_face_eyes.append(eye)
		var brow := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(hsize.x * 0.24, hsize.y * 0.035, 0.02)
		brow.mesh = bm
		brow.material_override = _face_mat
		brow.position = Vector3(s * hsize.x * 0.22, hsize.y * 0.18, zf)
		brow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		head.add_child(brow)
		_face_brows.append(brow)
	_face_mouth = MeshInstance3D.new()
	var mm := BoxMesh.new()
	mm.size = Vector3(hsize.x * 0.34, hsize.y * 0.04, 0.02)
	_face_mouth.mesh = mm
	_face_mouth.material_override = _face_mat
	_face_mouth.position = Vector3(0.0, -hsize.y * 0.24, zf)
	_face_mouth.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	head.add_child(_face_mouth)
	_set_face("neutral")

func _set_face(mode: String) -> void:
	if _face_mouth == null or not part_defs.has("head"):
		return
	var hsize: Vector3 = part_defs["head"].size
	var eye_y := 1.0
	var mouth_y := 1.0
	var mouth_x := 1.0
	var brow_rot := 0.12
	var brow_y := hsize.y * 0.18
	match mode:
		"hurt":
			brow_rot = 0.44
			brow_y = hsize.y * 0.19
			eye_y = 0.7
			mouth_y = 2.4
			mouth_x = 0.72
		"out":
			eye_y = 0.16
			brow_rot = 0.02
			brow_y = hsize.y * 0.16
			mouth_y = 1.8
			mouth_x = 0.62
		"dead":
			eye_y = 0.14
			brow_rot = -0.06
			brow_y = hsize.y * 0.15
			mouth_y = 3.2
			mouth_x = 0.8
		_:
			eye_y = 1.0
			brow_rot = 0.12
			brow_y = hsize.y * 0.18
			mouth_y = 1.0
			mouth_x = 1.0
	for i in _face_eyes.size():
		var brow: MeshInstance3D = _face_brows[i]
		var s := -1.0 if i == 0 else 1.0
		brow.rotation.z = s * brow_rot
		brow.position.y = brow_y
		(_face_eyes[i] as MeshInstance3D).scale.y = eye_y
	_face_mouth.scale = Vector3(mouth_x, mouth_y, 1.0)

func _make_part(pname: String, def: Dictionary) -> RigidBody3D:
	var body := RigidBody3D.new()
	body.name = pname
	body.mass = def.mass
	body.position = def.pos
	body.collision_layer = 2
	body.collision_mask = 3
	body.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	body.freeze = true
	body.linear_damp = 0.05
	body.angular_damp = 0.4
	body.can_sleep = true
	# swept collision for the dynamic ragdoll: fast-falling / blasted parts hit
	# walls and the floor instead of tunnelling through them (Jolt LinearCast)
	body.continuous_cd = true
	if _body_mat == null:
		_body_mat = PhysicsMaterial.new()
		_body_mat.friction = 0.8
		_body_mat.bounce = 0.02
	body.physics_material_override = _body_mat
	body.contact_monitor = true
	body.max_contacts_reported = 3
	body.set_meta("person", self)
	body.set_meta("part", pname)

	# visual: baked Rthro body-part mesh (fallback: plain box)
	var mi := MeshInstance3D.new()
	if _part_meshes.has(pname):
		mi.mesh = _part_meshes[pname]
	else:
		var bm := BoxMesh.new()
		bm.size = def.size
		mi.mesh = bm
	mi.material_override = _skin_mat
	if _part_meshes.has(pname):
		mi.scale = Vector3(build, height, build)
	body.add_child(mi)

	# collision: slightly smaller than the visual mesh
	var shape: Shape3D
	# Head, hands and feet are rounded (capsules): sharp box edges make the floor
	# contact flip between corners, and on a light end part that fights the
	# joint limit and pops the foot off the ankle for a frame.
	var col_xf := Transform3D.IDENTITY
	if pname.begins_with("foot"):
		var fc := CapsuleShape3D.new()
		fc.radius = minf(def.size.x, def.size.y) * 0.47
		fc.height = def.size.z * 0.96
		shape = fc
		col_xf = Transform3D(Basis(Vector3.RIGHT, PI * 0.5), Vector3.ZERO)   # along the foot
	elif pname == "head":
		# skull: rounded so it rolls on the floor instead of tipping on edges
		var hc2 := CapsuleShape3D.new()
		hc2.radius = minf(def.size.x, def.size.z) * 0.5
		hc2.height = maxf(def.size.y, hc2.radius * 2.0 + 0.01)
		shape = hc2
	elif pname.begins_with("hand"):
		var hc := CapsuleShape3D.new()
		hc.radius = minf(def.size.x, def.size.z) * 0.47
		hc.height = maxf(def.size.y * 0.96, hc.radius * 2.0 + 0.01)
		shape = hc
	elif def.shape == "box":
		var bs := BoxShape3D.new()
		bs.size = def.size * 0.95
		shape = bs
	else:
		var cs := CapsuleShape3D.new()
		cs.radius = def.radius
		cs.height = def.height
		shape = cs
	var col := CollisionShape3D.new()
	col.shape = shape
	col.transform = col_xf
	body.add_child(col)

	add_child(body)
	body.body_entered.connect(_on_body_entered.bind(pname))
	return body

# ---------------------------------------------------------------- helpers

func _attached() -> Array:
	var out: Array = []
	for n in parts:
		if not part_detached[n]:
			out.append(n)
	return out

## Person-space transforms of the attached parts.
func _local_xforms() -> Dictionary:
	var inv := global_transform.affine_inverse()
	var out := {}
	for n in parts:
		if not part_detached[n]:
			out[n] = inv * (parts[n] as RigidBody3D).global_transform
	return out

## Pose the kinematic parts. The last two frames are kept in person space
## so the motion can be handed to the physics engine when the body falls.
func _apply_pose(xf: Dictionary, snap := false) -> void:
	var gt := global_transform
	_prev_xf = _cur_xf if not snap else {}
	_cur_xf = {}
	for n in xf:
		if part_detached.get(n, true) or not parts.has(n):
			continue
		var b: RigidBody3D = parts[n]
		var g := gt * (xf[n] as Transform3D)
		b.global_transform = g
		_cur_xf[n] = g
	if snap:
		_prev_xf = _cur_xf.duplicate()

## Velocity of an animated part over the last tick (world space).
func _anim_velocity(n: String) -> Array:
	if not _prev_xf.has(n) or not _cur_xf.has(n):
		return [Vector3.ZERO, Vector3.ZERO]
	var inv_dt := float(Engine.physics_ticks_per_second)
	var a: Transform3D = _prev_xf[n]
	var c: Transform3D = _cur_xf[n]
	var lv: Vector3 = (c.origin - a.origin) * inv_dt
	var av := Vector3.ZERO
	var dq := (c.basis.orthonormalized() * a.basis.orthonormalized().inverse()).get_rotation_quaternion()
	if dq.w < 0.0:
		dq = -dq
	if dq.get_angle() > 0.0001:
		av = dq.get_axis() * dq.get_angle() * inv_dt
	return [lv, av]

func _camera_local():
	var vp := get_viewport()
	if vp == null:
		return null
	var cam := vp.get_camera_3d()
	if cam == null:
		return null
	return to_local(cam.global_position)

# ---------------------------------------------------------------- per tick

func _physics_process(delta: float) -> void:
	_clock += delta
	if audio != null:
		audio.tick(delta)
	if _face_t > 0.0:
		_face_t = maxf(0.0, _face_t - delta)
		if _face_t <= 0.0:
			_set_face("dead" if dead else ("out" if out_cold else "neutral"))
	_recent_dmg = maxf(0.0, _recent_dmg - delta * RECENT_DECAY)
	_pelvis_dmg = maxf(0.0, _pelvis_dmg - delta * RECENT_DECAY)
	for s in _leg_dmg:
		_leg_dmg[s] = maxf(0.0, _leg_dmg[s] - delta * RECENT_DECAY * 0.6)
	_impact_cd = maxf(0.0, _impact_cd - delta)
	_kneel_cd = maxf(0.0, _kneel_cd - delta)
	_bleed_tick(delta)
	if gfx != null and is_inside_tree():
		gfx.tick(delta, _bleeds, _bleed_rate() if not _bleeds.is_empty() else 0.0)
	match state:
		"idle", "stagger":
			_standing_tick(delta)
			if state == "stagger" and not anim.busy():
				state = "idle"
		"getup":
			_apply_pose(getup.update(delta))
			_floor_motion_tick(delta)
		"hold":
			_apply_pose(pose_hold)
		"down", "dead":
			_physics_phase(delta)

## Standing / walking: balance and feet first, then the animation layers.
func _standing_tick(delta: float) -> void:
	# (re)plant the feet when the node was placed from outside (spawn, teleport)
	if _loco_xf == null or not (global_transform as Transform3D).is_equal_approx(_loco_xf):
		loco.reset(global_transform)
	_body_condition(delta)
	if ai != null:
		ai.tick(delta)
	if state != "idle" and state != "stagger":
		return      # the condition sent the body down / to its knees
	loco.update(delta)
	var nx: Transform3D = loco.node_xform()
	global_transform = nx
	_loco_xf = nx
	anim.foot_targets = loco.foot_targets(nx)
	anim.loco_layer = loco.body_layer()
	anim.walking = loco.gait
	if ai != null and ai.look_point != null:
		anim.look_target = to_local(ai.look_point)
	elif ai != null and ai.alarm > 0.0 or ai != null and ai.mode in ["walk", "flee", "cover", "run_open", "circles"]:
		anim.look_target = to_local(global_position + (loco.v_des as Vector3).normalized() * 6.0 + Vector3.UP * 1.5) if (loco.v_des as Vector3).length() > 0.1 else null
	else:
		anim.look_target = _camera_local()
	_apply_pose(anim.update(delta))
	if loco.fall_request and not ragdoll and not dead:
		_stumble_fall()

## How much grip the floor has here: blood turns it slick.
func _ground_grip(pos: Vector3) -> float:
	if gfx == null or gfx.gore == null:
		return 1.0
	var wet: float = gfx.gore.blood_at(pos, 0.14)
	return clampf(1.0 - wet * 0.85, 0.0, 1.0)

func _on_step(pos: Vector3, _foot: String, speed: float) -> void:
	if audio == null or speed < 0.25:
		return
	var wet := 0.0
	if gfx != null and gfx.gore != null:
		wet = gfx.gore.blood_at(pos, 0.14)
	audio.step(wet)

## A foot slid on blood: the person has to catch themselves.
func _on_slip(pos: Vector3, severity: float, _foot: String) -> void:
	if gfx != null and gfx.gore != null:
		gfx.gore.smear(pos, loco.com_v.normalized(), 0.05 + severity * 0.08, 0.35 * clampf(severity, 0.2, 1.0), 0.5)
	if audio != null:
		audio.play("step_blood", -4.0 - severity * 4.0, rng.randf_range(0.9, 1.05))
	if ai != null:
		ai.on_slip(severity)

## Plant the locomotion at the node's current transform (stance feet).
func _sync_loco() -> void:
	loco.reset(global_transform)
	_loco_xf = global_transform
	anim.foot_targets = loco.foot_targets(global_transform)
	anim.loco_layer = {}

## The feet could not catch the body: it goes down the way it was going.
func _stumble_fall() -> void:
	loco.fall_request = false
	state = "down"
	anim.reset_motion()
	_buckle = ""
	_go_physical()
	_nudge_upper(loco.fall_dir, 0.5, Vector3.ZERO)

func _physics_phase(delta: float) -> void:
	_phys_t += delta
	var max_spd := 0.0
	for n in parts:
		var b: RigidBody3D = parts[n]
		if b.freeze:
			continue
		var spd := b.linear_velocity.length()
		_last_speed[n] = spd
		if not part_detached[n]:
			max_spd = maxf(max_spd, spd)
	_update_temp_exceptions(delta)
	if state == "dead":
		# muscle tone drains: almost instantly for a head kill, a little
		# slower for body kills (the body sags and stumbles before it drops)
		var tau := 0.07 if _death_kind == "head" else 0.42
		var k0 := 0.3 if _death_kind == "head" else 0.75
		var tone := k0 * exp(-_phys_t / tau)
		muscles.drive(Muscles.crumple_pose(), {}, tone)
		return
	# out cold: alive but limp, no muscle tone and no floor decisions until it wakes
	if out_cold:
		if blood < BLOOD_KNEEL:
			_wake(false)
		else:
			_out_cold_t -= delta
			if _out_cold_t > 0.0:
				_rest_t += delta
				muscles.drive(Muscles.rest_pose(), {}, 0.04)
				return
			_wake(true)
	# alive on the floor
	if max_spd < DOWN_SETTLE_SPEED:
		_rest_t += delta
	else:
		_rest_t = 0.0
	var tones := {}
	var target: Dictionary
	var tone := 0.0
	if _phys_t < BRACE_TIME + (0.35 if _impact_t >= 0.0 else 0.0) and _rest_t < 0.3:
		var fall := _fall_dir_pelvis()
		if _impact_t < 0.0:
			_fall_dir_keep = fall
		# a weak, bleeding body hardly protects itself; a strong one reaches
		# out hard
		var will := clampf((blood - BLOOD_COLLAPSE) / (1.0 - BLOOD_COLLAPSE), 0.15, 1.0)
		target = Muscles.brace_pose(_fall_dir_keep, _buckle, clampf(_phys_t / 0.18, 0.0, 1.0) * lerpf(0.45, 1.0, will))
		tone = 0.55 * lerpf(0.5, 1.0, will)
		_check_impact()
		if _impact_t >= 0.0:
			# landed: the arms give and fold to soak it up, the head keeps off
			# the floor for a moment, then everything lets go
			_impact_t += delta
			var u := clampf(_impact_t / 0.3, 0.0, 1.0)
			target = Rig.blend(target, Muscles.absorb_pose(_fall_dir_keep), u)
			for s2 in ["l", "r"]:
				tones["upperarm_" + s2] = lerpf(tone, 0.16, u)
				tones["forearm_" + s2] = lerpf(tone, 0.1, u)
			tones["head"] = 0.5 * will
		if _buckle != "":
			for n in ["thigh_", "shin_", "foot_"]:
				tones[n + _buckle] = 0.03
	elif _roll_t > 0.0:
		target = _roll_tick(delta)
		tone = 0.32
	else:
		target = _floor_pose(delta)
		tone = _floor_tone()
	muscles.drive(target, tones, tone)
	var act := false
	if _floor_next < 0.0:
		var wait := DOWN_GETUP_DELAY * float(traits.getup) + _floor_t
		var settled: bool = _phys_t > wait and _rest_t > 0.45
		# A body that cannot stand still tries to roll or crawl: its own
		# writhing keeps it from ever going still, so waiting for the forced
		# timer would leave it lying there doing nothing for six seconds.
		var restless: bool = _phys_t > wait + 1.2 and not _legs_can_stand()
		act = settled or restless or _phys_t > DOWN_FORCE_GETUP + _floor_t
	else:
		# later tries: after the pause, once still (or a little later anyway,
		# a writhing body never quite comes to rest)
		act = _phys_t > _floor_next and (_rest_t > 0.3 or _phys_t > _floor_next + 1.2)
	if act and _roll_t <= 0.0:
		_floor_action()

## The first moment the falling body meets the floor (hands, elbows, knees,
## hips or chest close to it while still dropping). A fast fall carries on as
## a roll over the shoulder / hip.
func _check_impact() -> void:
	if _impact_t >= 0.0 or _phys_t < 0.08:
		return
	var floor_y := global_position.y
	var pel: RigidBody3D = parts["pelvis"]
	var low := 9.0
	for n in ["hand_l", "hand_r", "forearm_l", "forearm_r", "torso", "pelvis", "shin_l", "shin_r"]:
		if parts.has(n) and not part_detached[n]:
			low = minf(low, (parts[n] as RigidBody3D).global_position.y - floor_y)
	var chest_h: float = (parts["torso"] as RigidBody3D).global_position.y - floor_y if parts.has("torso") and not part_detached["torso"] else pel.global_position.y - floor_y
	if low > 0.09 and chest_h > 0.42:
		return
	_impact_t = 0.0
	var v := pel.linear_velocity
	var hv := Vector3(v.x, 0.0, v.z)
	if hv.length() > 2.3 and not dead:
		# momentum rolls the body over: about the horizontal axis across the
		# direction it's going (a sideways fall rolls over the shoulder)
		var axis := Vector3.UP.cross(hv.normalized())
		var w := clampf((hv.length() - 2.3) * 1.6, 0.0, 3.5)
		for n in ["torso", "pelvis"]:
			if parts.has(n) and not part_detached[n]:
				(parts[n] as RigidBody3D).angular_velocity += axis * w

func _fall_dir_pelvis() -> Vector3:
	var v := Vector3.ZERO
	var m := 0.0
	for n in ["torso", "head", "pelvis"]:
		if parts.has(n) and not part_detached[n]:
			var b: RigidBody3D = parts[n]
			v += b.linear_velocity * b.mass
			m += b.mass
	if m > 0.0:
		v /= m
	var pel: RigidBody3D = parts["pelvis"]
	# where the chest is relative to the hips also tells the fall direction
	if parts.has("torso") and not part_detached["torso"]:
		var lean: Vector3 = parts["torso"].global_position - pel.global_position
		v += Vector3(lean.x, 0.0, lean.z) * 3.0
	v.y = 0.0
	return pel.global_transform.basis.orthonormalized().inverse() * v

func _on_body_entered(_other: Node, pname: String) -> void:
	if state != "down" and state != "dead":
		return
	# has_meta first: get_meta(name, default) still logs an engine error for a
	# body that has no "person" meta (a frag, a prop), which spammed the log
	# every time a downed body bumped into something that was not a person.
	if _other is RigidBody3D and _other.has_meta("person") and _other.get_meta("person") == self:
		return
	if _impact_cd > 0.0 or not parts.has(pname):
		return
	var spd: float = _last_speed.get(pname, 0.0)
	if spd < IMPACT_MIN_SPEED:
		return
	_impact_cd = 0.1
	var b: RigidBody3D = parts[pname]
	var pos := b.global_position
	var tiny := pname in ["hand_l", "hand_r", "forearm_l", "forearm_r", "foot_l", "foot_r"]
	var core := pname in ["torso", "pelvis", "head"]
	var strength := clampf(spd / 6.0, 0.15, 1.0)
	var vol := clampf(remap(spd, IMPACT_MIN_SPEED, 7.0, -15.0, -1.0), -16.0, -1.0) - (4.0 if tiny else 0.0) + (2.0 if core else 0.0)
	_fx().play("thud", vol, randf_range(0.82, 1.12) * (1.25 if tiny else (0.86 if core else 1.0)))
	if spd > 2.6:
		_fx().dust_burst(pos, Vector3.UP, int(remap(strength, 0.0, 1.0, 3.0, 14.0)), 0.7 + strength * 1.6)
	_fx().slam.emit(pos, strength)
	# a bloody part slapping the floor or a wall splats and throws drops
	var bl: float = gfx.blood_on(pname) if gfx != null else 0.0
	if gfx != null and gfx.gore != null and (bl > 0.15 or (core and not _bleeds.is_empty())) and spd > IMPACT_SPLAT_SPEED * 0.8:
		var g = gfx.gore
		var vel := b.linear_velocity
		g.splat_toward(pos, vel if vel.length() > 0.3 else Vector3.DOWN, rng.randi_range(0, 1), clampf(0.12 + spd * 0.04, 0.12, 0.4) * clampf(bl * 2.0, 0.6, 1.4), 0.5)
		g.spray(pos, Vector3.UP - vel.normalized() * 0.3, int(clampf(spd * 2.0, 4.0, 18.0) * clampf(bl * 2.0, 0.5, 1.5)), 0.4 + spd * 0.06, 70.0, 0.9, self)

# ---------------------------------------------------------------- damage

## Play one of the 12 hand-authored reaction scenarios by id (used by the
## reaction benchmark/viewer). The head:critical scenario runs the real hit
## pipeline (it is lethal).
func play_reaction(id: String) -> bool:
	if dead or ragdoll or not parts.has("torso"):
		return false
	var plan: Dictionary = Reactions.build_designed(id)
	if plan.is_empty():
		return false
	var bits := id.split(":")
	if bits.size() != 4:
		return false
	var part: String = bits[0]
	var intensity: String = bits[1]
	var direction: String = bits[2]
	if not parts.has(part) or part_detached[part]:
		return false
	var side_x := 1.0 if part.ends_with("_l") else -1.0
	var dir_local: Vector3
	var hit_offset: Vector3
	match direction:
		"front":
			dir_local = Vector3(0, 0, 1)
			hit_offset = Vector3(0, 0, -0.12)
		"back":
			dir_local = Vector3(0, 0, -1)
			hit_offset = Vector3(0, 0, 0.12)
		_:
			dir_local = Vector3(-side_x, 0, 0)
			hit_offset = Vector3(side_x * 0.12, 0, 0)
	var hit_world: Vector3 = parts[part].global_position + global_transform.basis * hit_offset
	var dir_world: Vector3 = global_transform.basis * dir_local
	if bool(plan.get("ragdoll_priority", false)):
		take_hit(part, hit_world, dir_world, 38.0)
		return true
	if state != "idle" and state != "stagger":
		return false
	var dmg_by := {"light": 8.0, "medium": 22.0, "heavy": 40.0, "critical": 80.0}
	_stagger(part, hit_world, dir_world, float(dmg_by.get(intensity, 8.0)), plan)
	return true

## impulse scales the push of the round (a shotgun pellet carries less than
## a rifle bullet, a blast fragment more).
func take_hit(part_name: String, world_pos: Vector3, dir: Vector3, damage: float, impulse := 1.0) -> void:
	if not parts.has(part_name):
		return
	_hit_impulse = impulse
	var mult := 1.0
	match part_name:
		"head": mult = 2.2
		"torso": mult = 1.15
		"pelvis": mult = 1.05
	_hurt(part_name, world_pos, dir, damage * mult)

func _hurt(pname: String, world_pos: Vector3, dir: Vector3, dmg: float) -> void:
	var body: RigidBody3D = parts[pname]
	if gfx != null:
		gfx.on_hit(pname, world_pos, dir, dmg, _thickness(pname, dir))
		gfx.flash_hit()
	_fx().play("squelch", randf_range(-8.0, -4.0), randf_range(0.85, 1.2))
	var snd := ""
	if audio != null and not part_detached[pname]:
		snd = audio.pain(dmg, pname)
		if snd == "shout":
			# a shout carries: people close by come fully alert, people across
			# the arena only prick up their ears (the AI weighs it by distance)
			AI.report_noise(global_position, 1.8)
	_add_wound(body, world_pos, dir, dmg)
	if not part_detached[pname]:
		_add_bleed(pname, world_pos, dmg)
		_record_anatomy(pname, world_pos, dmg)
		wound_count += 1
		_hit_callout(pname, world_pos, dmg)
		if not dead and not out_cold:
			_face_t = 0.9
			_set_face("hurt")
		_hit_voice(pname, snd)
	if ai != null and not dead:
		ai.on_hit(dir, dmg)

	# a severed piece is just meat now: it bleeds and gets knocked around,
	# but the person it came off doesn't feel it
	if part_detached[pname]:
		part_hp[pname] = float(part_hp[pname]) - dmg
		_bullet_push(body, world_pos, dir, dmg)
		return

	part_hp[pname] = float(part_hp[pname]) - dmg
	var destroyed_now := false
	if part_hp[pname] <= 0.0 and not part_destroyed[pname]:
		destroyed_now = true
		_on_part_destroyed(pname, world_pos, dir, dmg)

	if dead or state == "down":
		# already on the floor: the round shoves the part it hit hard
		if not part_detached[pname] and not body.freeze:
			_bullet_push(body, world_pos, dir, dmg, 1.55 if dead else 1.35, 0.12)
		return
	if destroyed_now and dead:
		return
	_react(pname, world_pos, dir, dmg, destroyed_now)

# ---------------------------------------------------------------- feedback helpers

func say_bark(text: String, kind := "idle") -> void:
	if dead:
		return
	var b = _ensure_barks()
	if b != null:
		b.say(text, kind)

## Wash the blood off this body (the sandbox clean-blood action).
func clean_blood() -> void:
	if gfx != null and gfx.has_method("clean_blood"):
		gfx.clean_blood()

func _ensure_barks():
	if barks == null and is_inside_tree():
		barks = Barks.new(self)
		add_child(barks)
	return barks

## Record which anatomy the round went through (drives the HUD readout and
## the X-ray highlight). Regions are named like the reference: chest, ribs,
## left lung, heart, skull, face, jaw, spine, pelvis, gut, left upper arm...
func _record_anatomy(pname: String, world_pos: Vector3, dmg: float) -> void:
	var base := pname.get_slice("_", 0)
	var side := pname.get_slice("_", 1)
	var body: RigidBody3D = parts[pname]
	var lp: Vector3 = body.to_local(world_pos)
	var sz: Vector3 = part_defs[pname].size
	var keys: Array = []
	match base:
		"head":
			if lp.y < -sz.y * 0.2:
				keys = ["jaw", "skull"]
			elif lp.z < 0.0 and lp.y < sz.y * 0.14:
				keys = ["face", "skull"]
			else:
				keys = ["skull"]
		"torso":
			if lp.z <= 0.0:
				keys.append("chest")
				if lp.y > -sz.y * 0.06:
					keys.append("ribs")
					if lp.y > sz.y * 0.08 and absf(lp.x) < sz.x * 0.16:
						keys.append("heart")
					else:
						keys.append("left lung" if lp.x > 0.0 else "right lung")
				else:
					keys.append("gut")
			else:
				keys = ["spine", "ribs"]
		"pelvis":
			keys.append("pelvis")
			if lp.z <= 0.0 and lp.y < sz.y * 0.1:
				keys.append("gut")
		"upperarm":
			keys = [("left " if side == "l" else "right ") + "upper arm"]
		"forearm":
			keys = [("left " if side == "l" else "right ") + "forearm"]
		"hand":
			keys = [("left " if side == "l" else "right ") + "hand"]
		"thigh":
			keys = [("left " if side == "l" else "right ") + "thigh"]
		"shin":
			keys = [("left " if side == "l" else "right ") + "shin"]
		"foot":
			keys = [("left " if side == "l" else "right ") + "foot"]
	for k in keys:
		anatomy[k] = float(anatomy.get(k, 0.0)) + dmg
	if _xray_on and _xray != null:
		_xray.refresh(anatomy)

## Big colour-coded hit-zone popup at the impact point.
func _hit_callout(pname: String, world_pos: Vector3, _dmg: float) -> void:
	var base := pname.get_slice("_", 0)
	var side := pname.get_slice("_", 1)
	var label := ""
	var col := Color(1.0, 0.86, 0.25)
	var crit := false
	match base:
		"head":
			var sz: Vector3 = part_defs["head"].size
			var lp: Vector3 = (parts["head"] as RigidBody3D).to_local(world_pos)
			if lp.y < -sz.y * 0.2:
				label = "JAW"
				col = Color(1.0, 0.56, 0.22)
			elif lp.z < 0.0 and lp.y < sz.y * 0.14:
				label = "FACE"
				col = Color(1.0, 0.56, 0.22)
			else:
				label = "HEAD"
				col = Color(1.0, 0.24, 0.2)
				crit = true
		"torso":
			var sz2: Vector3 = part_defs["torso"].size
			var lp2: Vector3 = (parts["torso"] as RigidBody3D).to_local(world_pos)
			if lp2.z > 0.02:
				label = "SPINE"
				col = Color(1.0, 0.56, 0.22)
			elif lp2.y > sz2.y * 0.02 and absf(lp2.x) < sz2.x * 0.2:
				label = "HEART"
				col = Color(1.0, 0.24, 0.2)
				crit = true
			else:
				label = "CHEST"
				col = Color(1.0, 0.24, 0.2)
				crit = true
		"pelvis":
			label = "PELVIS"
			col = Color(1.0, 0.56, 0.22)
		"thigh":
			label = ("LEFT " if side == "l" else "RIGHT ") + "LEG"
		"shin":
			label = ("LEFT " if side == "l" else "RIGHT ") + "SHIN"
		"foot":
			label = ("LEFT " if side == "l" else "RIGHT ") + "FOOT"
		"upperarm":
			label = ("LEFT " if side == "l" else "RIGHT ") + "ARM"
		"forearm":
			label = ("LEFT " if side == "l" else "RIGHT ") + "FOREARM"
		"hand":
			label = ("LEFT " if side == "l" else "RIGHT ") + "HAND"
	if label == "":
		return
	if part_destroyed.get(pname, false):
		crit = true
	var b = _ensure_barks()
	if b != null:
		b.zone(label, col, world_pos, crit)

## Turn the voice event into on-screen barks: red pain lines / orange chips.
func _hit_voice(pname: String, snd: String) -> void:
	if snd == "" or dead:
		return
	var base := pname.get_slice("_", 0)
	var chip := ""
	match base:
		"thigh", "shin", "foot":
			chip = ["My leg!", "My leg!", "Ahh, my leg!"][rng.randi() % 3]
		"upperarm", "forearm", "hand":
			chip = ["My arm!", "My arm!", "Agh, my arm!"][rng.randi() % 3]
		"torso":
			chip = ["My chest!", "Can't breathe!", "My ribs!"][rng.randi() % 3]
		"pelvis":
			chip = ["My gut!", "My hip!"][rng.randi() % 2]
		"head":
			chip = "My head!"
	var b = _ensure_barks()
	if b == null:
		return
	match snd:
		"scream":
			b.say(["Argh!", "Aaaaagh!", "Agh—!"][rng.randi() % 3], "pain")
			if chip != "" and rng.randf() < 0.55:
				b.say(chip, "chip")
		"shout":
			if rng.randf() < 0.7:
				b.say(["Watch it!", "Hey—!", "What the—!"][rng.randi() % 3], "alarm")
			if chip != "" and rng.randf() < 0.35:
				b.say(chip, "chip")
		"grunt":
			if chip != "" and rng.randf() < 0.5:
				b.say(chip, "chip")
			elif rng.randf() < 0.25:
				b.say(["Ugh!", "Gah!"][rng.randi() % 2], "pain")

## Wake up from out-cold: clear the limp state, restore the face and reset the
## floor timers so the body can get up right away.
func _wake(say := true) -> void:
	if not out_cold:
		return
	out_cold = false
	_out_cold_t = 0.0
	_face_t = 0.0
	_set_face("neutral")
	_getup_tries = 0
	_floor_next = -1.0
	_floor_t = 0.0
	if audio != null:
		audio.play("gasp", -8.0, rng.randf_range(0.95, 1.05))
	if say:
		say_bark(["Wha—? Where am I?", "Ugh... what happened?", "I'm... I'm awake."][rng.randi() % 3], "idle")

## Revive someone who is out cold (F key): wake and stand back up.
func revive() -> bool:
	if dead or not out_cold:
		return false
	_wake(false)
	if _legs_can_stand():
		_start_getup("getup")
	else:
		_floor_action()
	say_bark(["I'm up... I'm up.", "Wha—? Where am I?", "I'm fine... I'm fine."][rng.randi() % 3], "idle")
	return true

## Toggle the cyan organ scan overlay on this body.
func set_xray(on: bool) -> void:
	if on:
		if _xray == null and is_inside_tree():
			_xray = Xray.new(self)
			add_child(_xray)
		if _xray != null:
			_xray.refresh(anatomy)
			_xray.visible = true
	elif _xray != null:
		_xray.visible = false
	_xray_on = on

## Short condition phrase for the HUD readout.
func condition_text() -> String:
	if dead:
		match death_reason:
			"HEADSHOT": return "Dead: headshot"
			"BLED OUT": return "Dead: bled out"
			"TORSO DESTROYED": return "Dead: chest destroyed"
			"LEG BLOWN OFF": return "Dead: leg destroyed"
			"BLOWN APART": return "Dead: blown apart"
			_: return "Dead: no pulse"
	if out_cold:
		return "Out cold"
	if blood < BLOOD_KNEEL:
		return "Critical, on the floor" if ragdoll else "Critical, swaying"
	if blood < BLOOD_WEAK:
		return "Drowsy, upright" if state in ["idle", "stagger"] else "Drowsy"
	if state == "getup":
		if _floor_kind == "crawl":
			return "Injured, crawling"
		if _floor_kind.begins_with("kneel"):
			return "Injured, kneeling"
		return "Injured, down"
	if state == "down":
		return "Injured, down"
	if wound_count > 0 or blood < 1.0:
		return "Injured, upright"
	return "Unhurt, upright"

## Heart rate for the vitals card: resting ~68, shock/pain speeds it up,
## out cold is slow, dead is flatline.
func heart_rate() -> int:
	if dead:
		return 0
	if out_cold:
		return 42 + int(4.0 * sin(_clock * 0.7 + float(get_instance_id() % 11)))
	var hurt := clampf(1.0 - blood, 0.0, 1.0) * 1.2 + _floor_hurt() * 0.5
	var bpm := 68.0 + hurt * 95.0 + float(wound_count) * 1.5
	if personality == "panicky":
		bpm += 8.0
	if state == "down" or state == "getup":
		bpm += 12.0
	return clampi(int(round(bpm)), 44, 220)

func _bullet_push(body: RigidBody3D, world_pos: Vector3, dir: Vector3, dmg: float, mul := 1.0, lift := 0.0) -> void:
	if body.freeze:
		return
	var j := BULLET_IMPULSE * clampf(sqrt(maxf(dmg, 1.0) / 30.0), 0.5, 1.6) * _hit_impulse * mul
	body.apply_impulse(dir.normalized() * j + Vector3.UP * (j * lift), world_pos - body.global_position)

func _react(pname: String, world_pos: Vector3, dir: Vector3, dmg: float, destroyed_now: bool) -> void:
	if state == "getup" or state == "hold":
		# shot while getting up / kneeling / crawling / held in a seated or
		# phone pose: knocked back down from the pose it is in right now,
		# with that pose's motion
		_knockdown(pname, world_pos, dir, dmg)
		return
	var base := pname.get_slice("_", 0)
	dmg /= float(traits.knock)
	var knock := false
	if destroyed_now:
		# lost a shin/foot -> can't stand any more; lost an arm -> the shock
		# goes through the shoulder that is left
		if base in ["shin", "foot"]:
			knock = true
		else:
			var up: String = part_defs[pname].parent
			while up != "" and part_detached.get(up, true):
				up = part_defs[up].parent
			if up == "":
				return
			pname = up
			dmg *= 1.4
	else:
		match base:
			"torso":
				_recent_dmg += dmg
				knock = _recent_dmg >= TORSO_KNOCK_ACCUM
			"pelvis":
				_pelvis_dmg += dmg
				knock = _pelvis_dmg >= PELVIS_KNOCK_ACCUM
			"thigh", "shin", "foot":
				var s := pname.get_slice("_", 1)
				_leg_dmg[s] += dmg
				var hits: Array = _leg_hits[s]
				hits.append(_clock)
				while not hits.is_empty() and _clock - float(hits[0]) > LEG_HIT_WINDOW:
					hits.pop_front()
				knock = _leg_dmg[s] >= LEG_KNOCK_ACCUM or hits.size() >= LEG_KNOCK_HITS
			"head":
				knock = dmg >= 25.0
	if knock and base in ["thigh", "shin", "foot"]:
		var s2 := pname.get_slice("_", 1)
		if loco.gait and loco.speed() > 1.6:
			# running when the leg is shot: the foot can't take the next
			# stride and the body pitches forward over it
			_knockdown(pname, world_pos, dir, dmg, true)
			return
		if not destroyed_now and _can_kneel(s2) and rng.randf() < float(traits.kneel):
			_register_injury(pname, world_pos, dir, dmg)
			_start_kneel(s2, rng.randf_range(0.9, 1.6) * float(traits.getup), 0.42, "kneel")
			return
	if knock:
		_knockdown(pname, world_pos, dir, dmg)
	else:
		_stagger(pname, world_pos, dir, dmg)

# ---------------------------------------------------------------- standing reactions

func _choose_reaction_style(pname: String, intensity: String) -> String:
	var base := pname.get_slice("_", 0)
	if intensity in ["heavy", "critical"] and base in ["upperarm", "forearm", "thigh", "shin"]:
		return "guard"
	if intensity == "light" and base in ["hand", "foot"]:
		return "recover"
	return "flinch"

func _stagger(pname: String, world_pos: Vector3, dir: Vector3, dmg: float, forced_plan: Dictionary = {}) -> void:
	if part_detached[pname]:
		return
	state = "stagger"
	var inv := global_transform.affine_inverse()
	var local_hit: Vector3 = inv * world_pos
	var local_dir: Vector3 = (inv.basis * dir).normalized()
	var plan: Dictionary = forced_plan
	if plan.is_empty():
		var intensity: String = Reactions.classify_intensity(dmg)
		var direction: String = Reactions.classify_direction(local_hit)
		plan = Reactions.build_plan(pname, intensity, direction, _choose_reaction_style(pname, intensity))
	anim.hit(pname, local_hit, local_dir, dmg, plan)
	_register_injury(pname, world_pos, dir, dmg)
	_hit_push(pname, world_pos, dir, dmg)

func _register_injury(pname: String, world_pos: Vector3, dir: Vector3, dmg: float) -> void:
	var base := pname.get_slice("_", 0)
	var s := pname.get_slice("_", 1)
	var kind := ""
	var sev := clampf(dmg / 45.0, 0.15, 0.9)
	var dur := 7.0
	match base:
		"upperarm", "forearm", "hand":
			kind = "arm_" + s
		"thigh", "shin", "foot":
			kind = "leg_" + s
			dur = 9.0
		"torso":
			kind = "torso"
		"pelvis":
			kind = "pelvis"
		"head":
			kind = "head"
			dur = 3.0
	if kind == "":
		return
	var body: RigidBody3D = parts[pname]
	var lp: Vector3 = body.to_local(world_pos)
	# outward surface normal at the wound: from the part's axis to the hit point
	var axis_p := Vector3(0.0, lp.y, 0.0)
	var nrm := lp - axis_p
	if nrm.length() < 0.01:
		nrm = body.global_transform.basis.inverse() * -dir
	nrm = nrm.normalized()
	# pin the wound onto the surface so the hand lands on skin, not inside
	var half: Vector3 = part_defs[pname].size * 0.5
	var surf := Vector3(lp.x, lp.y, lp.z)
	if absf(nrm.x) * half.z > absf(nrm.z) * half.x:
		surf.x = signf(nrm.x) * half.x * 0.92
	else:
		surf.z = signf(nrm.z) * half.z * 0.92
	anim.add_injury(kind, pname, surf, nrm, sev, dur)

# ---------------------------------------------------------------- going physical

func _go_physical() -> void:
	if ragdoll:
		return
	ragdoll = true
	out_cold = false
	_out_cold_t = 0.0
	_phys_t = 0.0
	_impact_t = -1.0
	_rest_t = 0.0
	_floor_t = 0.0
	_floor_next = -1.0
	_roll_t = 0.0
	_writhe_in = 0.0
	for n in parts:
		if part_detached[n]:
			continue
		var b: RigidBody3D = parts[n]
		# carry the animated motion into the simulation (no freeze-frame pop)
		var vel := _anim_velocity(n)
		var lv: Vector3 = vel[0]
		var av: Vector3 = vel[1]
		# make sure the physics server has the pose the node shows (a body
		# moved together with its parent, e.g. right after spawning, may
		# still sit at its old server position and would snap there)
		var node_xf := b.global_transform
		b.freeze = false
		b.sleeping = false
		PhysicsServer3D.body_set_state(b.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, node_xf)
		b.linear_velocity = lv.limit_length(6.0)
		b.angular_velocity = av.limit_length(20.0)
	_add_temp_exceptions()

## Parts posed into each other by the animation (a hand pressed on a wound)
## get a temporary collision exception until they have separated.
func _add_temp_exceptions() -> void:
	_temp_exceptions.clear()
	var space := get_world_3d().direct_space_state if is_inside_tree() else null
	if space == null:
		return
	for n in parts:
		if part_detached[n]:
			continue
		for other in _overlapping(space, n):
			if other == n or (part_defs[other].parent == n) or (part_defs[n].parent == other):
				continue
			var pair := [n, other]
			pair.sort()
			if _temp_exceptions.has(pair):
				continue
			parts[pair[0]].add_collision_exception_with(parts[pair[1]])
			_temp_exceptions.append(pair)

func _overlapping(space: PhysicsDirectSpaceState3D, n: String) -> Array:
	var out: Array = []
	var b: RigidBody3D = parts[n]
	for c in b.get_children():
		if c is CollisionShape3D:
			var q := PhysicsShapeQueryParameters3D.new()
			q.shape = c.shape
			q.transform = b.global_transform * c.transform
			q.collision_mask = 2
			q.margin = 0.005
			for r in space.intersect_shape(q, 16):
				var o = r.collider
				if o != b and o is RigidBody3D and o.get_meta("person", null) == self:
					out.append(String(o.get_meta("part")))
	return out

func _update_temp_exceptions(delta: float) -> void:
	if _temp_exceptions.is_empty():
		return
	_temp_check -= delta
	if _temp_check > 0.0:
		return
	_temp_check = 0.2
	var space := get_world_3d().direct_space_state
	for pair in _temp_exceptions.duplicate():
		if not _overlapping(space, pair[0]).has(pair[1]):
			parts[pair[0]].remove_collision_exception_with(parts[pair[1]])
			_temp_exceptions.erase(pair)

func _clear_temp_exceptions() -> void:
	for pair in _temp_exceptions:
		if parts.has(pair[0]) and parts.has(pair[1]):
			parts[pair[0]].remove_collision_exception_with(parts[pair[1]])
	_temp_exceptions.clear()

# ---------------------------------------------------------------- knockdown

func _knockdown(pname: String, world_pos: Vector3, dir: Vector3, dmg: float, trip := false) -> void:
	_leave_floor_motion()
	if ragdoll or dead:
		return
	var run_v: Vector3 = loco.com_v if (state == "idle" or state == "stagger") else Vector3.ZERO
	state = "down"
	anim.reset_motion()
	var base := pname.get_slice("_", 0)
	_buckle = pname.get_slice("_", 1) if base in ["thigh", "shin", "foot"] else ""
	_go_physical()
	var d := dir.normalized() if dir.length() > 0.01 else -global_transform.basis.z
	# heavy rounds hit harder: the upper body is driven back and lifted, and
	# the trunk is kicked over around the axis across the shot
	var k := clampf(dmg / 35.0, 0.6, 2.2) * _hit_impulse
	var lift := Vector3(0.0, clampf((dmg - 38.0) / 42.0, 0.0, 1.3) * _hit_impulse, 0.0)
	var topple := Vector3.UP.cross(d) * (0.9 * k)
	if trip and run_v.length() > 0.5:
		# momentum carries the upper body on over the leg that gave out
		_nudge_upper(run_v.normalized(), 1.0 + run_v.length() * 0.25, Vector3(0.0, 0.4, 0.0))
		if parts.has("shin_" + _buckle) and not part_detached["shin_" + _buckle]:
			var shb: RigidBody3D = parts["shin_" + _buckle]
			shb.linear_velocity -= run_v * 0.5
	if parts.has(pname) and not part_detached[pname]:
		_bullet_push(parts[pname], world_pos, d, dmg)
	match base:
		"thigh", "shin", "foot":
			# the knee gives way: it folds forward and the hip drops onto it
			var shin_name := "shin_" + _buckle
			if parts.has(shin_name) and not part_detached[shin_name]:
				var sh: RigidBody3D = parts[shin_name]
				sh.angular_velocity += sh.global_transform.basis.x * -4.5
				sh.linear_velocity += d * 0.6
			# and the body goes over toward the leg that gave out (it can't
			# just sink straight down into a sit when already dipping on it)
			var side_v: Vector3 = global_transform.basis.x * (1.0 if _buckle == "l" else -1.0)
			var fall_d := (d + side_v * 0.7)
			fall_d.y = 0.0
			_nudge_upper(fall_d.normalized() if fall_d.length() > 0.01 else d, 0.42 * k, lift * 0.4)
		"torso":
			# winded and staggered: the chest is driven back, the legs go soft
			_nudge_upper(d, 0.9 * k, lift)
			_kick_over(topple)
		"pelvis":
			_nudge_upper(d, 0.35 * k, lift * 0.5)
			_kick_over(topple * 0.8)
		"head":
			_nudge_upper(d, 0.5 * k, lift * 0.7)
			_kick_over(topple * 0.6)
		_:
			_nudge_upper(d, 0.5 * k, lift * 0.5)
	# a hard non-lethal knock can put the lights out for a few seconds
	if base in ["torso", "pelvis", "head"] and dmg >= 60.0 and blood >= 0.55 and floor_acts and rng.randf() < 0.5:
		out_cold = true
		_out_cold_t = rng.randf_range(3.5, 5.0)
		_face_t = 0.0
		_set_face("out")
	_fx().play("squelch", -6.0, 0.9)

## Kick the trunk over around the horizontal axis across the shot direction.
func _kick_over(spin: Vector3) -> void:
	for n in ["torso", "pelvis"]:
		if parts.has(n) and not part_detached[n]:
			(parts[n] as RigidBody3D).angular_velocity += spin

## Horizontal push on the upper body, growing with height (the hips stay put).
func _nudge_upper(d: Vector3, speed: float, extra: Vector3) -> void:
	var dh := Vector3(d.x, 0.0, d.z)
	if dh.length() < 0.01:
		return
	dh = dh.normalized()
	for n in ["pelvis", "torso", "head", "upperarm_l", "upperarm_r", "forearm_l", "forearm_r", "hand_l", "hand_r"]:
		if not parts.has(n) or part_detached[n]:
			continue
		var b: RigidBody3D = parts[n]
		var hf := clampf((b.global_position.y - global_position.y - 0.9) / 0.8, 0.0, 1.0)
		b.linear_velocity += dh * speed * (0.25 + hf * 0.75) + extra

# ---------------------------------------------------------------- get up

## mode: "getup" (stand up), "fail" (try, but give out part way: too weak),
## "crawl" (prone: drag the body forward on the elbows a few times).
func _start_getup(mode := "getup") -> void:
	if dead or not ragdoll:
		return
	if out_cold:
		_wake(false)
	if audio != null:
		audio.effort(mode)
	if mode != "crawl":
		if not can_get_up:
			return
		for leg in ["thigh_l", "shin_l", "foot_l", "thigh_r", "shin_r", "foot_r", "pelvis", "torso"]:
			if part_detached.get(leg, true):
				can_get_up = false
				return
	elif part_detached.get("torso", true) or part_detached.get("pelvis", true):
		return
	var pel: RigidBody3D = parts["pelvis"]
	var torso: RigidBody3D = parts["torso"]
	var front: Vector3 = -torso.global_transform.basis.z
	var prone := front.y < 0.0
	# heading: prone -> toward the head, supine -> toward the feet
	var head_pos: Vector3 = parts["head"].global_position if not part_detached["head"] else torso.global_position + torso.global_transform.basis.y * 0.3
	var axis: Vector3 = head_pos - pel.global_position
	axis.y = 0.0
	if axis.length() < 0.05:
		axis = -torso.global_transform.basis.y
		axis.y = 0.0
	if axis.length() < 0.01:
		axis = -global_transform.basis.z
	axis = axis.normalized()
	if mode == "crawl" and not prone:
		return
	var fwd := axis if prone else -axis
	var hip_center: Vector3 = (parts["thigh_l"].global_transform * (part_defs["thigh_l"].pivot - part_defs["thigh_l"].pos) \
		+ parts["thigh_r"].global_transform * (part_defs["thigh_r"].pivot - part_defs["thigh_r"].pos)) * 0.5
	var ahead: float = (getup.PRONE_STAND_AHEAD if prone else getup.SUPINE_STAND_AHEAD) * height
	if mode == "crawl":
		ahead = 0.0
	var origin := Vector3(hip_center.x, global_position.y, hip_center.z) + fwd * ahead
	# move this node to the spot where the body will stand (parts stay put)
	var saved := {}
	for n in parts:
		saved[n] = (parts[n] as RigidBody3D).global_transform
	for n in parts:
		if part_detached[n]:
			continue
		var b: RigidBody3D = parts[n]
		b.linear_velocity = Vector3.ZERO
		b.angular_velocity = Vector3.ZERO
		b.freeze = true
	global_transform = Transform3D(Basis.looking_at(fwd, Vector3.UP), origin)
	for n in parts:
		(parts[n] as RigidBody3D).global_transform = saved[n]
	_clear_temp_exceptions()
	var captured: Dictionary = rig.capture(_local_xforms())
	var miss := {}
	for n in parts:
		if part_detached[n]:
			miss[n] = true
	_getup_fail_at = -1.0
	if mode == "crawl":
		getup.start_crawl(captured, rng.randi_range(2, 3), miss, _drag_leg())
		_floor_kind = "crawl"
	else:
		getup.start(captured, prone, anim.stance, miss)
		_floor_kind = "getup"
		_getup_tries += 1
		if mode == "fail":
			# the arms / legs give out part way up
			_getup_fail_at = getup.duration * rng.randf_range(0.38, 0.6)
	state = "getup"
	_prev_xf = {}
	_cur_xf = {}

func _finish_getup() -> void:
	ragdoll = false
	state = "idle"
	_floor_kind = ""
	_getup_fail_at = -1.0
	_getup_tries = 0
	_kneel_cd = 2.5
	anim.reset_motion()
	anim.missing = {}
	for n in parts:
		if part_detached[n]:
			anim.missing[n] = true
	# the feet are where the get-up put them: plant them there
	_sync_loco()
	_apply_pose(anim.update(0.0))

# ---------------------------------------------------------------- kinematic floor motions

## Kneels, get-ups and crawls run as keyed motions with the parts frozen.
func _floor_motion_tick(delta: float) -> void:
	if _getup_fail_at > 0.0 and getup.time >= _getup_fail_at:
		# too weak: the arms / the legs give out part way up
		_give_out(0.12)
		return
	if _floor_kind == "kneel_hold":
		_kneel_t += delta
		if blood < BLOOD_COLLAPSE:
			_give_out(0.35)
			return
		# the bleeding has slowed: gather up and stand again (weak)
		if _kneel_t > 5.0 * float(traits.getup) and _bleed_rate() < 0.0025 and blood > BLOOD_COLLAPSE + 0.06:
			_start_kneel(_kneel_side, 0.2, 0.15, "kneel")
		return
	if getup.done:
		if _floor_kind == "crawl":
			_give_out(0.0)
		else:
			_finish_getup()

## Interrupt a kneel / get-up / crawl: the parts stay frozen at the current
## pose, so _go_physical() takes over from it (with its motion).
func _leave_floor_motion() -> void:
	if state == "getup":
		ragdoll = false
		_floor_kind = ""
		_getup_fail_at = -1.0

## Strength gives out: go down from whatever is happening right now.
func _give_out(nudge: float) -> void:
	if dead:
		return
	var fwd := -global_transform.basis.z
	_leave_floor_motion()
	if ragdoll:
		return
	state = "down"
	anim.reset_motion()
	_buckle = ""
	_go_physical()
	if nudge > 0.0:
		_nudge_upper(fwd, nudge, Vector3.ZERO)
	_floor_t = rng.randf_range(0.5, 2.0)

func _can_kneel(s: String, weak := false) -> bool:
	if ragdoll or dead or not (state == "idle" or state == "stagger"):
		return false
	if not weak and _kneel_cd > 0.0:
		return false
	var o := "r" if s == "l" else "l"
	for n in ["thigh_", "shin_", "foot_"]:
		if part_detached.get(n + o, true) or part_detached.get(n + s, true):
			return false
	if part_detached.get("torso", true) or part_detached.get("pelvis", true):
		return false
	if not weak and float((anim.injuries.get("leg_" + o, {}) as Dictionary).get("sev", 0.0)) > 0.5:
		return false
	return blood >= BLOOD_COLLAPSE and loco.speed() < 1.6

## Drop to one knee (leg `s` gives way). kind "kneel": stand again after
## `hold` s; "kneel_hold": stay down (blood loss) until it passes or collapses.
func _start_kneel(s: String, hold: float, drop_t: float, kind: String) -> void:
	_kneel_side = s
	var miss := {}
	for n in parts:
		if part_detached[n]:
			miss[n] = true
	var captured: Dictionary = rig.capture(_local_xforms())
	anim.reset_motion()
	getup.start_kneel(captured, s, anim.stance, miss, -1.0 if kind == "kneel_hold" else hold, drop_t)
	state = "getup"
	_floor_kind = kind
	_kneel_t = 0.0
	_getup_fail_at = -1.0
	if drop_t > 0.3:
		_fx().play("thud", -14.0, 1.15)

## The leg to drag when crawling: the worse injured (or a missing) one.
func _drag_leg() -> String:
	var best := ""
	var bs := 0.3
	for s in ["l", "r"]:
		var sev := float((anim.injuries.get("leg_" + s, {}) as Dictionary).get("sev", 0.0))
		if part_detached.get("shin_" + s, true) or part_detached.get("foot_" + s, true):
			sev = 2.0
		if sev > bs:
			bs = sev
			best = s
	return best

func _is_prone() -> bool:
	if part_detached.get("torso", true):
		return false
	return (-(parts["torso"] as RigidBody3D).global_transform.basis.z).y < 0.0

# ---------------------------------------------------------------- condition while standing

## Wounds make a leg weak (limp); blood loss makes the whole body weak, then
## unsteady, then it can't stay on its feet.
func _body_condition(delta: float) -> void:
	for s in ["l", "r"]:
		var inj: Dictionary = anim.injuries.get("leg_" + s, {})
		var lim := float(inj.get("sev", 0.0)) * clampf(float(inj.get("remaining", 0.0)) / 2.0, 0.0, 1.0)
		loco.limp[s] = clampf(lim * float(traits.pain), 0.0, 1.0)
	loco.strength = clampf(remap(blood, BLOOD_DEATH, 0.85, 0.35, 1.0), 0.35, 1.0)
	if blood >= BLOOD_WEAK:
		return
	# light-headed: the body sways and has to catch itself
	_sway_t -= delta
	if _sway_t <= 0.0:
		var a := rng.randf() * TAU
		var m := (BLOOD_WEAK - blood) * 0.9 * rng.randf_range(0.5, 1.0)
		loco.push(Vector3(sin(a), 0.0, cos(a)) * m)
		_sway_t = rng.randf_range(0.7, 1.6) * clampf(blood / BLOOD_WEAK, 0.5, 1.0)
	if blood < BLOOD_COLLAPSE + 0.02:
		_give_out(0.25)
	elif blood < BLOOD_KNEEL and not _blood_kneeled:
		var s2 := "l" if float(loco.limp.l) >= float(loco.limp.r) else "r"
		if _can_kneel(s2, true):
			_blood_kneeled = true
			_start_kneel(s2, -1.0, 0.75, "kneel_hold")

## A round moves the body: the centre of mass is shoved along the shot,
## off-centre hits turn it, a leg hit makes the knee dip.
const PUSH_MAG := {"torso": 0.25, "pelvis": 0.3, "head": 0.15, "upperarm": 0.08, "forearm": 0.06,
	"hand": 0.04, "thigh": 0.12, "shin": 0.1, "foot": 0.08}
func _hit_push(pname: String, world_pos: Vector3, dir: Vector3, dmg: float) -> void:
	if ragdoll or dead:
		return
	var base := pname.get_slice("_", 0)
	var k := clampf(dmg / 30.0, 0.2, 2.0) * _hit_impulse
	var dh := Vector3(dir.x, 0.0, dir.z)
	if dh.length() < 0.01:
		return
	dh = dh.normalized()
	var dv: Vector3 = dh * float(PUSH_MAG.get(base, 0.06)) * k * float(traits.push)
	loco.push(dv)
	var c: Vector3 = global_transform * Vector3(rig.hip_center.x, 0.0, rig.hip_center.z)
	var r := world_pos - c
	r.y = 0.0
	loco.spin(clampf(r.cross(dv).y * 12.0, -2.5, 2.5))
	if base in ["thigh", "shin", "foot"]:
		loco.buckle(pname.get_slice("_", 1), 0.3 * k)
	elif base in ["head", "torso"]:
		# a heavy body hit makes them duck and hunch for a moment
		loco.duck = maxf(loco.duck, clampf(dmg / 90.0, 0.08, 0.55) * _hit_impulse)

# ---------------------------------------------------------------- blood

## How far a round travels through part `pname` going along `dir` (m).
func _thickness(pname: String, dir: Vector3) -> float:
	var sz: Vector3 = part_defs[pname].size
	var b: Basis = (parts[pname] as RigidBody3D).global_transform.basis.orthonormalized()
	var ld := (b.inverse() * dir.normalized()).abs()
	# the slab the ray crosses: the smallest axis-limited path through the box
	var t := 1e9
	for i in 3:
		if ld[i] > 0.05:
			t = minf(t, sz[i] / ld[i])
	return clampf(t * 0.8, 0.06, 0.4)

## Something bloody landed on this body (another person's blood).
func add_stain(pname: String, world_pos: Vector3, size: float, _unused := 0.0) -> void:
	if gfx != null:
		gfx.add_stain(pname, world_pos, size)

func body_rids() -> Array:
	return gfx.body_rids() if gfx != null else []

func _add_bleed(pname: String, world_pos: Vector3, dmg: float) -> void:
	var base := pname.get_slice("_", 0)
	var body: RigidBody3D = parts[pname]
	var rate := float(BLEED_RATE.get(base, 0.003)) * clampf(dmg / 30.0, 0.3, 2.0) * float(traits.bleed) * bleed_mult
	_bleeds.append({"part": pname, "local": body.to_local(world_pos), "rate": rate,
		"tau": 40.0 if base in ["torso", "pelvis"] else 25.0})

func _bleed_rate() -> float:
	var t := 0.0
	for b in _bleeds:
		t += float(b.rate)
	return t

func _pick_bleed() -> Dictionary:
	var tot := _bleed_rate()
	var x := rng.randf() * tot
	for b in _bleeds:
		x -= float(b.rate)
		if x <= 0.0:
			return b
	return _bleeds[_bleeds.size() - 1]

func _bleed_tick(delta: float) -> void:
	if _bleeds.is_empty():
		return
	var total := 0.0
	for i in range(_bleeds.size() - 1, -1, -1):
		var b: Dictionary = _bleeds[i]
		if part_detached.get(b.part, true):
			_bleeds.remove_at(i)
			continue
		# wounds clot; a dead heart stops pumping and they just ooze out
		b.rate = float(b.rate) * exp(-delta / float(b.tau))
		if dead:
			# no pressure any more: the wounds drain with gravity and pool
			b.rate = float(b.rate) * exp(-delta / 22.0)
		if float(b.rate) < (0.00012 if dead else 0.00025):
			_bleeds.remove_at(i)
			continue
		total += float(b.rate)
	if _bleeds.is_empty():
		return
	if not dead:
		blood = maxf(0.0, blood - total * delta)
		if blood < BLOOD_DEATH:
			_bleed_out()
			return
	# the visible side (drops, soaking, pools, trails) is in PersonGore

## Blood loss is fatal: the body just goes.
func _bleed_out() -> void:
	_collapse(-global_transform.basis.z, global_position, 0.0, "", true)

# ---------------------------------------------------------------- alive on the floor

## 0..1: how much this body hurts / how weak it is.
func _floor_hurt() -> float:
	var h := 0.0
	for k in anim.injuries:
		h = maxf(h, float(anim.injuries[k].sev))
	for n in part_detached:
		if part_detached[n] and part_defs[n].parent != "" and not part_detached.get(part_defs[n].parent, true):
			h = 1.0
	return clampf(maxf(h, (1.0 - blood) * 1.6), 0.0, 1.0)

## On the floor and hurt: the body curls around the wound, knees come up,
## a hand goes to it, and it rocks; calmer bodies just lie there.
func _floor_pose(_delta: float) -> Dictionary:
	var hurt := _floor_hurt()
	var rest: Dictionary = Muscles.rest_pose()
	# only once really lying down: a curl while still kneeling / sitting
	# would hold the body up in a tuck instead of letting it go over
	var ty: float = (parts["torso"] as RigidBody3D).global_position.y if not part_detached.get("torso", true) else 0.0
	if ty < 0.36 * height:
		_writhe_in = minf(1.0, _writhe_in + _delta / 1.2)
	else:
		_writhe_in = maxf(0.0, _writhe_in - _delta / 0.3)
	hurt *= _writhe_in
	if hurt < 0.15 or blood < BLOOD_COLLAPSE:
		return rest
	var ws := "l"
	var best := -1.0
	var leg := ""
	for k in anim.injuries:
		var sv := float(anim.injuries[k].sev)
		if sv > best:
			best = sv
			var pn: String = anim.injuries[k].part
			if pn.ends_with("_l") or pn.ends_with("_r"):
				ws = pn.get_slice("_", 1)
			else:
				ws = "l" if (anim.injuries[k].local as Vector3).x >= 0.0 else "r"
			leg = ws if k.begins_with("leg") else ""
	var os := "r" if ws == "l" else "l"
	var sg := 1.0 if ws == "l" else -1.0
	var w := 0.5 + 0.5 * sin(_clock * 1.9 + float(get_instance_id() % 7))
	var d := {
		"torso": Vector3(-20.0 - 10.0 * w, 0.0, sg * 6.0 * w), "head": Vector3(-18.0, 0.0, 0.0),
		"thigh_l": Vector3(45.0 + 15.0 * w, 0.0, 6.0), "thigh_r": Vector3(45.0 + 15.0 * w, 0.0, -6.0),
		"shin_l": Vector3(-80.0, 0.0, 0.0), "shin_r": Vector3(-80.0, 0.0, 0.0),
		"upperarm_" + ws: Vector3(50.0, 0.0, -sg * 22.0), "forearm_" + ws: Vector3(100.0, 0.0, 0.0),
		"upperarm_" + os: Vector3(28.0, 0.0, -sg * 15.0), "forearm_" + os: Vector3(70.0, 0.0, 0.0),
	}
	if leg != "":
		d["thigh_" + leg] = Vector3(70.0 + 10.0 * w, 0.0, sg * 4.0)
		d["shin_" + leg] = Vector3(-105.0, 0.0, 0.0)
	return Rig.blend(rest, Rig.from_deg(d), clampf(hurt * (0.65 + 0.35 * w), 0.0, 1.0))

func _floor_tone() -> float:
	var hurt := _floor_hurt() * _writhe_in
	return (0.12 + hurt * 0.16) * clampf(blood / 0.7, 0.35, 1.0)

## True when the body still has the whole set of bones it needs to push
## itself up on.
func _legs_can_stand() -> bool:
	if not can_get_up:
		return false
	for n in ["thigh_l", "shin_l", "foot_l", "thigh_r", "shin_r", "foot_r", "pelvis", "torso"]:
		if part_detached.get(n, true):
			return false
	return true

## Decide what a living body on the floor does next.
func _floor_action() -> void:
	var legs_ok := _legs_can_stand()
	var drag := _drag_leg()
	var weak := blood < BLOOD_KNEEL
	var prone := _is_prone()
	if not floor_acts and legs_ok:
		_start_getup("getup")
		return
	if _getup_tries >= 2 and rng.randf() < 0.15:
		_getup_tries = 0
	# a body that is whole, has the strength and has room above it simply gets
	# up; everything else is a choice between standing, rolling, crawling and
	# lying still, and that choice follows what is actually wrong with it
	var headroom := _headroom()
	match _choose_recovery(legs_ok, weak, drag, prone, headroom):
		"getup":
			# a body short of blood tries anyway, and sometimes gives out
			_start_getup("fail" if weak else "getup")
		"crawl":
			_start_getup("crawl")
		"roll":
			_roll_over("front" if drag != "" else "side")
		_:
			pass
	if state == "getup" or _roll_t > 0.0:
		return
	_floor_next = _phys_t + rng.randf_range(1.8, 3.6)

## What a downed body does next. A whole, strong body with room above it just
## gets up; everything else is weighed by what is actually wrong with it.
func _choose_recovery(legs_ok: bool, weak: bool, drag: String, prone: bool, headroom: float) -> String:
	if legs_ok and not weak and drag == "" and headroom > 1.15:
		return "getup"
	return _weighted_pick(_recovery_weights(legs_ok, weak, drag, prone, headroom))

## How far the space above the chest goes before it hits something, so a body
## that came down under a table or against a wall does not try to stand up
## through it. Returns a large number when there is nothing overhead.
func _headroom() -> float:
	if not is_inside_tree() or part_detached.get("torso", true) or not parts.has("torso"):
		return 9.0
	var space := get_world_3d().direct_space_state
	if space == null:
		return 9.0
	var b: RigidBody3D = parts["torso"]
	var from: Vector3 = b.global_position + Vector3.UP * 0.3
	var q := PhysicsRayQueryParameters3D.create(from, from + Vector3.UP * 2.5)
	var skip: Array[RID] = []
	for n in parts:
		if parts[n] is CollisionObject3D:
			skip.append((parts[n] as CollisionObject3D).get_rid())
	q.exclude = skip
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return 9.0
	return maxf(0.0, (hit["position"] as Vector3).y - b.global_position.y)

## Weights for the four things a downed body can do next. Standing needs whole
## legs, some blood and room above; crawling needs to be face down and drags a
## wrecked leg behind; rolling gets a body off its back when standing is out of
## the question; lying still is what a badly bleeding body mostly does.
func _recovery_weights(legs_ok: bool, weak: bool, drag: String, prone: bool, headroom: float) -> Dictionary:
	var torso_ok: bool = not part_detached.get("torso", true)
	var w := {"getup": 0.0, "crawl": 0.0, "roll": 0.0, "rest": 0.3}
	if legs_ok:
		w.getup = (1.0 if not weak else 0.8) * clampf(1.0 - 0.35 * float(_getup_tries), 0.2, 1.0)
		w.getup *= 0.05 if headroom < 1.15 else 1.0
		w.getup *= 0.55 if drag != "" else 1.0
	if prone and torso_ok:
		w.crawl = 0.9 + (0.8 if drag != "" else 0.0)
	if not prone and torso_ok and not part_detached.get("pelvis", true):
		w.roll = 0.55
		if not legs_ok or headroom < 1.15 or drag != "":
			w.roll += 0.7
	if weak:
		w.rest += 0.55
	return w

func _weighted_pick(w: Dictionary) -> String:
	var total := 0.0
	for k in w:
		total += maxf(float(w[k]), 0.0)
	if total <= 0.0:
		return "rest"
	var r := rng.randf() * total
	for k in w:
		var v := maxf(float(w[k]), 0.0)
		if r < v:
			return k
		r -= v
	return "rest"

## Roll from the back onto the side (or all the way onto the front, to
## crawl): the far knee bends and the far arm reaches across the chest, and
## the body is turned about its spine over ~0.8 s, the way a person pushes
## off the floor with that foot and swings the arm over.
func _roll_over(goal := "side") -> void:
	if part_detached.get("torso", true) or part_detached.get("pelvis", true):
		return
	_roll_goal = goal
	_roll_sgn = -1.0 if rng.randf() < 0.5 else 1.0
	# a wounded side: roll onto the other side and hold the wound
	var hs := _hurt_side()
	if hs != "":
		_roll_sgn = 1.0 if hs == "l" else -1.0
	_roll_t = 0.85 if goal == "side" else 1.2
	_rest_t = 0.0

func _hurt_side() -> String:
	var best := 0.0
	var side := ""
	for k in anim.injuries:
		var sv := float(anim.injuries[k].sev)
		var pn: String = anim.injuries[k].part
		if sv > best and (pn.ends_with("_l") or pn.ends_with("_r")):
			best = sv
			side = pn.get_slice("_", 1)
	return side

func _facing_y() -> float:
	return (-(parts["torso"] as RigidBody3D).global_transform.basis.z).y

func _roll_tick(delta: float) -> Dictionary:
	_roll_t -= delta
	var fy := _facing_y()
	var done := fy < 0.3 if _roll_goal == "side" else fy < -0.45
	if done or part_detached.get("torso", true):
		_roll_t = 0.0
		_rest_t = 0.0
	else:
		# turn the trunk about the spine; gravity and the floor do the rest
		var m := 0.0
		for n in ["torso", "pelvis", "head"]:
			if parts.has(n) and not part_detached[n]:
				m += (parts[n] as RigidBody3D).mass
		var tb: Basis = (parts["torso"] as RigidBody3D).global_transform.basis
		var axis: Vector3 = tb.y.normalized() * _roll_sgn
		# speed-controlled: push until the trunk turns at a steady human
		# pace (~3 rad/s), past the side gravity takes over for the front
		var w_now: float = (parts["torso"] as RigidBody3D).angular_velocity.dot(axis)
		var w_want := 2.6 if _roll_goal == "side" else 3.2
		if _roll_goal == "front" and fy < 0.15:
			# Past the tipping point a real body keeps turning instead of
			# going limp. Gravity alone sometimes left it stalled on its side
			# until the roll timed out, so keep a mild turn going and commit
			# harder once the roll is running out of time.
			w_want = 2.4 if _roll_t < 0.5 else 0.9
		var k := clampf((w_want - w_now) * 4.0, 0.0, 9.0) * m * float(height)
		(parts["torso"] as RigidBody3D).apply_torque(axis * k * 0.6)
		(parts["pelvis"] as RigidBody3D).apply_torque(axis * k * 0.4)
	# far side = the side that lifts
	var fs := "l" if _roll_sgn > 0.0 else "r"
	var ns := "r" if fs == "l" else "l"
	var sg := 1.0 if fs == "l" else -1.0
	var d := {
		"head": Vector3(-20.0, sg * -25.0, 0.0), "torso": Vector3(-12.0, sg * -12.0, 0.0),
		"thigh_" + fs: Vector3(65.0, 0.0, -sg * 18.0), "shin_" + fs: Vector3(-95.0, 0.0, 0.0),
		"thigh_" + ns: Vector3(25.0, 0.0, sg * 4.0), "shin_" + ns: Vector3(-40.0, 0.0, 0.0),
		"upperarm_" + fs: Vector3(85.0, 0.0, -sg * 35.0), "forearm_" + fs: Vector3(45.0, 0.0, 0.0),
		"upperarm_" + ns: Vector3(30.0, 0.0, sg * 25.0), "forearm_" + ns: Vector3(30.0, 0.0, 0.0),
	}
	return Rig.blend(Muscles.rest_pose(), Rig.from_deg(d), 0.9)

# ---------------------------------------------------------------- explosions

## A blast at `center`: fragments wound the parts facing it, the shock wave
## throws the body (falloff with distance), close enough and it's fatal.
func blast(center: Vector3, radius: float, power := 1.0) -> void:
	_last_blast_ms = Time.get_ticks_msec()
	var ref: Vector3 = (parts["pelvis"] as RigidBody3D).global_position
	if parts.has("torso") and not part_detached["torso"]:
		ref = (parts["torso"] as RigidBody3D).global_position
	var off := ref - center
	var dist := off.length()
	if dist > radius:
		return
	var f := pow(1.0 - dist / radius, 1.5) * power
	var dir := off.normalized() if dist > 0.01 else Vector3.UP
	var dh := Vector3(dir.x, 0.0, dir.z)
	if f < 0.02:
		return
	# fragments: the closest parts take most of it
	var near: Array = []
	for n in parts:
		if not part_detached[n]:
			near.append([n, (parts[n] as RigidBody3D).global_position.distance_to(center)])
	near.sort_custom(func(a, b): return float(a[1]) < float(b[1]))
	var total := 150.0 * f
	var share := [0.36, 0.24, 0.16, 0.12, 0.12]
	for i in range(mini(share.size(), near.size())):
		var n: String = near[i][0]
		if part_detached.get(n, true) or dead and i > 2:
			continue
		var b: RigidBody3D = parts[n]
		var pos := b.global_position - (b.global_position - center).normalized() * 0.06
		var dmg: float = total * float(share[i])
		if gfx != null:
			gfx.on_tear(n, pos, dir, dmg)
		_add_wound(b, pos, dir, dmg)
		_add_bleed(n, pos, dmg)
		part_hp[n] = float(part_hp[n]) - dmg
		if not dead:
			_register_injury(n, pos, dir, dmg)
		if part_hp[n] <= 0.0 and not part_destroyed[n]:
			_on_part_destroyed(n, pos, dir, dmg * 1.5)
	if ai != null and not dead:
		ai.on_hit(dir, total)
	if gfx != null and gfx.gore != null and f > 0.25:
		gfx.gore.gibs(ref, dir, int(4 + f * 10.0), 3.0 + f * 3.0, f > 0.5, "mix")
		if f > 0.55:
			gfx.gore.gibs(ref, dir, int(2 + f * 6.0), 3.4, true, "torso")
	# the shock wave
	if not dead and not ragdoll and f < 0.16:
		if state == "idle" or state == "stagger":
			# the shock wave shoves the whole body: a sway far out, stumbling
			# steps closer in (the step logic decides if it's caught)
			var hd := dh.normalized() if dh.length() > 0.01 else -global_transform.basis.z
			loco.push(hd * lerpf(0.35, 1.6, clampf(f / 0.16, 0.0, 1.0)) * float(traits.push))
			loco.spin(rng.randf_range(-0.8, 0.8) * f / 0.16)
			anim.hit("torso", to_local(ref), (global_transform.affine_inverse().basis * dir).normalized(), 30.0, {})
			state = "stagger"
		return
	if not dead:
		_leave_floor_motion()
		if not ragdoll:
			state = "down"
			anim.reset_motion()
			_buckle = ""
			_go_physical()
	for n in parts:
		var b: RigidBody3D = parts[n]
		if b.freeze:
			continue
		var pd := b.global_position - center
		var pf := clampf(1.0 - pd.length() / radius, 0.0, 1.0)
		var pdir := pd.normalized() if pd.length() > 0.01 else Vector3.UP
		var v := (pdir * 7.5 + Vector3.UP * 3.5) * pf * power * rng.randf_range(0.8, 1.15)
		if part_detached[n]:
			v *= 1.5
		b.linear_velocity += v.limit_length(14.0)
		b.angular_velocity += Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(-1, 1)) * 6.0 * pf

## Hold this body frozen in an existing person-space pose (the CrowdDirector
## hands over an ambient person's walking / seated / phone pose when it
## promotes it, so the hit starts from the pose the player saw).
func enter_hold(xf: Dictionary) -> void:
	if dead or xf.is_empty():
		return
	pose_hold = {}
	for n in xf:
		pose_hold[n] = xf[n]
	state = "hold"
	_apply_pose(pose_hold, true)

func _enable_ai() -> void:
	if ai == null:
		ai = AI.new(self)

## Turn the wander / flee brain on or off.
func set_ai(on: bool) -> void:
	ai_enabled = on
	if on:
		if is_inside_tree() and loco != null:
			_enable_ai()
	else:
		if ai != null:
			ai._release()
		ai = null
		if loco != null:
			loco.v_des = Vector3.ZERO
			loco.yaw_des = null
			loco.run = 0.0

# ---------------------------------------------------------------- destruction

## A bullet hole punched into the skin: a small disc laid flat on the surface
## so it reads as a hole with a torn rim and a ring of blood soak, instead of
## the old dark pellet sitting proud of the body. It follows the part it hit
## because it is parented to that rigid body.
## Put a hole on a body without dealing damage, for marks that already happened
## while the soldier was alive and should still be there when he drops.
func mark_wound(part_name: String, world_pos: Vector3, dir: Vector3, damage := 34.0) -> void:
	if not parts.has(part_name):
		return
	var body = parts[part_name]
	if body == null:
		return
	_add_wound(body, world_pos, dir, damage, false)

func _add_wound(body: RigidBody3D, world_pos: Vector3, dir: Vector3, dmg := 30.0,
		allow_exit := true, size_mul := 1.0) -> void:
	if body == null or _wound_mats.is_empty():
		return
	var n := -dir.normalized()
	if n.length() < 0.001:
		n = Vector3.UP
	# a bigger round tears a bigger hole; heavy hits carry a wider blood ring,
	# and higher gore tiers widen every hole a little
	var gl := 1
	var gn := get_node_or_null("/root/Gore")
	if gn != null:
		gl = clampi(int(gn.level), 0, 3)
	var size := clampf(0.030 + dmg * 0.0007, 0.030, 0.085) * size_mul * (1.0 + 0.07 * float(gl))
	var pname := str(body.get_meta("part", ""))
	var lp := body.to_local(world_pos)
	var ln := (body.global_transform.basis.orthonormalized().inverse() * n).normalized()
	var site := _find_site(body, lp, pname, size)
	if not site.is_empty():
		# another round in the same place: dig the cavity wider and deeper
		_dig_cavity(site, world_pos, dir, dmg)
		if allow_exit:
			_add_exit_wound(body, world_pos, dir, dmg)
		return

	var mi := MeshInstance3D.new()
	mi.mesh = _wound_mesh
	mi.material_override = _wound_mats[randi() % _wound_mats.size()]
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	body.add_child(mi)
	# lie in the surface: quad faces +Z, so +Z of the basis is the outward normal
	var roll := randf_range(0.0, TAU)
	mi.transform = _surface_xf(lp, ln, roll, size)
	_wounds.append(mi)
	_cavities.append({
		"body": body, "pname": pname, "local": lp, "n": ln, "roll": roll,
		"decal": mi, "size": size, "dig": 0.0, "level": 0,
		"radius": 0.0, "depth": 0.0, "root": null, "crater": null,
		"chips": [], "through": false,
	})
	_trim_wounds()
	if allow_exit:
		_add_exit_wound(body, world_pos, dir, dmg)

## Local transform of a wound decal/cavity on `body`: +Z is the outward
## surface normal and the X/Y plane lies tangent to the skin.
func _surface_xf(lp: Vector3, ln: Vector3, roll: float, w: float, lift := 0.004) -> Transform3D:
	var up := Vector3.UP if absf(ln.dot(Vector3.UP)) < 0.95 else Vector3.FORWARD
	var xa := up.cross(ln).normalized()
	var ya := ln.cross(xa).normalized()
	var b := Basis(ln, roll) * Basis(xa, ya, ln)
	# scale the tangent axes directly: Basis.scaled() scales rows, which on a
	# rotated basis stretches the quad into a metre-long sheared sheet
	return Transform3D(Basis(b.x * w, b.y * w, b.z), lp + ln * lift)

## Nearest existing wound site on this part that a new hit would land in.
func _find_site(body: RigidBody3D, lp: Vector3, pname: String, size: float) -> Dictionary:
	var lim := 0.09
	if pname != "" and part_defs.has(pname):
		var sz: Vector3 = part_defs[pname].size
		lim = minf(sz.x, sz.z) * 0.36
	var best := {}
	var best_d := 1e9
	for s in _cavities:
		if s.get("body") != body:
			continue
		var sp: Vector3 = s.get("local", Vector3.ZERO)
		var dist := sp.distance_to(lp)
		var tol := 0.032 + float(s.get("radius", 0.0)) * 0.7 + size * 0.25
		tol = minf(tol, lim)
		if dist <= tol and dist < best_d:
			best = s
			best_d = dist
	return best

func _trim_wounds() -> void:
	while _wounds.size() > MAX_WOUNDS:
		var old_mi = _wounds.pop_front()
		for i in range(_cavities.size() - 1, -1, -1):
			var s: Dictionary = _cavities[i]
			if s.get("decal") == old_mi:
				var root = s.get("root")
				if is_instance_valid(root):
					root.queue_free()
				_cavities.remove_at(i)
		if is_instance_valid(old_mi):
			old_mi.queue_free()
	for i in range(_cavities.size() - 1, -1, -1):
		if not is_instance_valid(_cavities[i].get("body")):
			_cavities.remove_at(i)

## A repeat hit in the same place: accumulate the dig, raise the hole level
## and grow the crater. Level 0 is a flat bullet hole, 1 a shallow crater,
## 2 a deep cavity showing fat and bone, 3 a hole blown right through.
func _dig_cavity(site: Dictionary, world_pos: Vector3, dir: Vector3, dmg: float) -> void:
	site["dig"] = float(site.get("dig", 0.0)) + clampf(dmg / 25.0, 0.6, 3.2)
	var dig: float = site.dig
	var lvl := 0
	if dig >= 3.5:
		lvl = 3
	elif dig >= 2.2:
		lvl = 2
	elif dig >= 1.0:
		lvl = 1
	var old_lvl: int = int(site.get("level", 0))
	if lvl <= old_lvl:
		if lvl >= 3:
			# already blown open: each extra hit chews the rim wider
			site["radius"] = minf(float(site.get("radius", 0.03)) * 1.07, _site_max_radius(site))
			_update_cavity(site)
			_cavity_gore(site, world_pos, dir, dmg, 0)
		return
	site["level"] = lvl
	var r0 := clampf(float(site.get("size", 0.05)) * 0.46, 0.016, 0.046)
	var rad_mul: float = [1.0, 1.14, 1.42, 1.72][lvl]
	var rad := minf(r0 * rad_mul, _site_max_radius(site))
	var thick := _site_thickness(site)
	var depth_mul: float = [0.0, 1.05, 1.75, 2.5][lvl]
	var dep := minf(thick * 0.95, rad * depth_mul)
	site["radius"] = maxf(rad, float(site.get("radius", 0.0)))
	site["depth"] = maxf(dep, 0.014)
	_update_cavity(site)
	_cavity_gore(site, world_pos, dir, dmg, lvl - old_lvl)
	if lvl >= 3 and not bool(site.get("through", false)):
		site["through"] = true
		_blow_through(site, world_pos, dir, dmg)

func _site_max_radius(site: Dictionary) -> float:
	var pname: String = str(site.get("pname", ""))
	if pname != "" and part_defs.has(pname):
		var sz: Vector3 = part_defs[pname].size
		return clampf(minf(sz.x, sz.z) * 0.31, 0.026, 0.082)
	return 0.06

func _site_thickness(site: Dictionary) -> float:
	var pname: String = str(site.get("pname", ""))
	if pname == "" or not part_defs.has(pname):
		return 0.12
	var sz: Vector3 = part_defs[pname].size
	var ln: Vector3 = site.get("n", Vector3.BACK)
	var t := 1e9
	for i in 3:
		if absf(ln[i]) > 0.05:
			t = minf(t, sz[i] / absf(ln[i]))
	return clampf(t * 0.85, 0.03, 0.34)

func _update_cavity(site: Dictionary) -> void:
	var body = site.get("body")
	if not is_instance_valid(body):
		return
	var lvl: int = int(site.get("level", 0))
	if lvl <= 0:
		return
	var lp: Vector3 = site.get("local", Vector3.ZERO)
	var ln: Vector3 = site.get("n", Vector3.BACK)
	var roll: float = float(site.get("roll", 0.0))
	var rad: float = float(site.get("radius", 0.03))
	var dep: float = float(site.get("depth", 0.03))
	# the flat decal grows into the soaked, torn ring around the crater
	var decal = site.get("decal")
	if is_instance_valid(decal):
		var w_sz := maxf(float(site.get("size", 0.05)) * (1.0 + 0.22 * float(lvl)), rad * 2.55)
		decal.transform = _surface_xf(lp, ln, roll, w_sz, 0.003 + 0.001 * float(lvl))
	# the bowl itself: ragged raw rim, layered meat wall and a black throat
	var root: Node3D = site.get("root")
	if root == null or not is_instance_valid(root):
		root = Node3D.new()
		root.name = "Cavity"
		body.add_child(root)
		site["root"] = root
		var crater := MeshInstance3D.new()
		crater.mesh = _crater_mesh
		crater.material_override = _crater_mat
		crater.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(crater)
		site["crater"] = crater
		_add_chips(site, root)
	var up := Vector3.UP if absf(ln.dot(Vector3.UP)) < 0.95 else Vector3.FORWARD
	var xa := up.cross(ln).normalized()
	var ya := ln.cross(xa).normalized()
	root.transform = Transform3D(Basis(ln, roll) * Basis(xa, ya, ln), lp + ln * (0.004 + 0.0008 * float(lvl)))
	var crater_node: MeshInstance3D = site.get("crater")
	if crater_node != null and is_instance_valid(crater_node):
		crater_node.scale = Vector3(rad, rad, dep)
	# fat globs and bone shards in the wall, uncovered as the hole deepens
	for c in site.get("chips", []):
		var cn: MeshInstance3D = c.get("node")
		if cn == null or not is_instance_valid(cn):
			continue
		cn.visible = lvl >= int(c.get("min_level", 1))
		var a: float = float(c.get("a", 0.0))
		var rr: float = float(c.get("rr", 0.6))
		var zz: float = float(c.get("zz", 0.1))
		cn.position = Vector3(cos(a) * rad * rr, sin(a) * rad * rr, -dep * zz)
		if str(c.get("kind", "fat")) == "bone":
			cn.rotation = c.get("rot", Vector3.ZERO)
			cn.scale = Vector3(rad * 0.55, rad * 0.9, rad * 0.55)
		else:
			cn.scale = Vector3.ONE * (rad * 0.28)

func _add_chips(site: Dictionary, root: Node3D) -> void:
	var chips: Array = site.get("chips", [])
	for i in 2:
		var fat := MeshInstance3D.new()
		fat.mesh = _chip_sphere
		fat.material_override = _chip_fat_mat
		fat.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		fat.visible = false
		root.add_child(fat)
		chips.append({"node": fat, "min_level": 1, "a": float(i) * 2.6 + 0.8,
			"rr": 0.66 + 0.08 * float(i), "zz": 0.1 + 0.08 * float(i), "kind": "fat"})
	var bones := 2 if str(site.get("pname", "")) == "head" else 3
	for i in bones:
		var bn := MeshInstance3D.new()
		bn.mesh = _chip_bone
		bn.material_override = _chip_bone_mat
		bn.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		bn.visible = false
		root.add_child(bn)
		var a := float(i) * TAU / float(bones) + 0.5
		chips.append({"node": bn, "min_level": 2 + (1 if i == 2 else 0), "a": a,
			"rr": 0.38 + 0.07 * float(i % 2), "zz": 0.3 + 0.12 * float(i % 2),
			"kind": "bone", "rot": Vector3(0.85 + 0.25 * float(i), a, 0.45)})
	site["chips"] = chips

func _cavity_gore(site: Dictionary, world_pos: Vector3, dir: Vector3, dmg: float, delta: int) -> void:
	var pname: String = str(site.get("pname", ""))
	var lvl: int = int(site.get("level", 0))
	var rad: float = float(site.get("radius", 0.03))
	var n := -dir.normalized()
	if n.length() < 0.001:
		n = Vector3.UP
	if gfx != null:
		gfx.paint(pname, world_pos, rad * 2.2, 1.0, 1.0)
		gfx.paint(pname, world_pos, rad * 3.2, 0.55, 0.35)
		gfx.streak(pname, world_pos, 0.3 + 0.15 * float(lvl), 0.7, 0.04 + rad * 0.35)
		if gfx.gore != null:
			var g = gfx.gore
			var inside := world_pos - n * minf(rad * 0.5, 0.04)
			var chunks := 1 + lvl + maxi(delta, 0) + int(dmg / 45.0)
			g.gibs(inside, dir, chunks, 2.8 + 0.55 * float(lvl), true, _gib_kind(pname))
			g.spray(world_pos - n * 0.02, -dir + Vector3(0, 0.24, 0), 8 + 7 * lvl, 0.95 + 0.12 * float(lvl), 48.0, 1.05, self)
			if lvl >= 2:
				g.mist(world_pos - n * 0.02, dir, 8 + 5 * lvl, 0.8 + 0.18 * float(lvl))
	var fx := _fx()
	if fx != null:
		fx.play("squelch", randf_range(-9.0, -5.0), randf_range(0.75, 1.05))

func _gib_kind(pname: String) -> String:
	var b := pname.get_slice("_", 0)
	if b == "head":
		return "head"
	if b in ["torso", "pelvis"]:
		return "torso"
	if b in ["upperarm", "forearm", "hand", "thigh", "shin", "foot"]:
		return "limb"
	return "mix"

## Level 3 broke through: tear open the far side as well and spray tissue out
## the back so the round really reads as having hollowed the body out.
func _blow_through(site: Dictionary, world_pos: Vector3, dir: Vector3, dmg: float) -> void:
	if not is_inside_tree():
		return
	var body = site.get("body")
	if not is_instance_valid(body):
		return
	var d := dir.normalized()
	if d.length() < 0.001:
		return
	var space := get_world_3d().direct_space_state
	if space == null:
		return
	var from := world_pos + d * 0.8
	var q := PhysicsRayQueryParameters3D.create(from, from - d * 1.6)
	var hit := space.intersect_ray(q)
	if hit.is_empty() or hit.get("collider") != body:
		return
	var far_pos: Vector3 = hit["position"]
	_add_wound(body, far_pos, -d, maxf(48.0, dmg), false, 1.45)
	var pname: String = str(site.get("pname", ""))
	var lvl: int = int(site.get("level", 3))
	if gfx != null:
		gfx.paint(pname, far_pos, 0.1 + 0.03 * float(lvl), 1.0, 1.0)
		gfx.paint(pname, far_pos, 0.2, 0.65, 0.4)
		if gfx.gore != null:
			gfx.gore.spray(far_pos, d + Vector3(0, 0.12, 0), 20 + 8 * lvl, 1.35, 30.0, 1.15, self)
			gfx.gore.gibs(far_pos, d, 2 + lvl, 3.6, true, _gib_kind(pname))

## Ragged bowl sunk into the body: raw rim, layered meat wall, fat and bone,
## then a near-black throat all the way down. Shared by every cavity.
static func _build_crater_mesh() -> ArrayMesh:
	var segs := 22
	var rings := [
		[1.00, 0.000, Color(0.17, 0.013, 0.014)],
		[0.93, 0.016, Color(0.42, 0.042, 0.046)],
		[0.85, 0.010, Color(0.36, 0.030, 0.034)],
		[0.75, -0.06, Color(0.30, 0.020, 0.024)],
		[0.62, -0.22, Color(0.21, 0.011, 0.016)],
		[0.47, -0.48, Color(0.12, 0.005, 0.009)],
		[0.30, -0.74, Color(0.055, 0.002, 0.004)],
		[0.13, -0.93, Color(0.015, 0.001, 0.001)],
		[0.02, -1.00, Color(0.005, 0.0004, 0.0005)],
	]
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var cols := PackedColorArray()
	var nr := rings.size()
	for i in segs:
		var a0 := TAU * float(i) / float(segs)
		var a1 := TAU * float(i + 1) / float(segs)
		for r in nr - 1:
			var r0: Array = rings[r]
			var r1: Array = rings[r + 1]
			var p00 := _crater_pt(r0, a0, r)
			var p10 := _crater_pt(r0, a1, r)
			var p01 := _crater_pt(r1, a0, r + 1)
			var p11 := _crater_pt(r1, a1, r + 1)
			var c0: Color = r0[2]
			var c1: Color = r1[2]
			_crater_tri(verts, norms, cols, p00, c0, a0, p10, c0, a1, p11, c1, a1)
			_crater_tri(verts, norms, cols, p00, c0, a0, p11, c1, a1, p01, c1, a0)
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_NORMAL] = norms
	arr[Mesh.ARRAY_COLOR] = cols
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return mesh

static func _crater_pt(ring: Array, a: float, ring_idx: int) -> Vector3:
	var rr: float = float(ring[0])
	var zz: float = float(ring[1])
	var k := float(ring_idx) * 0.55
	var rag := 1.0 + (0.10 - 0.008 * float(ring_idx)) * sin(a * 5.0 + 1.1 + k) + (0.065 - 0.006 * float(ring_idx)) * sin(a * 11.0 + 0.3 + k * 1.7) + 0.03 * sin(a * 17.0 + 2.0 + k)
	var r := rr * rag
	return Vector3(cos(a) * r, sin(a) * r, zz)

static func _crater_tri(verts: PackedVector3Array, norms: PackedVector3Array, cols: PackedColorArray,
		p0: Vector3, c0: Color, a0: float, p1: Vector3, c1: Color, a1: float,
		p2: Vector3, c2: Color, a2: float) -> void:
	verts.append(p0)
	norms.append(Vector3(-cos(a0), -sin(a0), 0.78).normalized())
	cols.append(c0)
	verts.append(p1)
	norms.append(Vector3(-cos(a1), -sin(a1), 0.78).normalized())
	cols.append(c1)
	verts.append(p2)
	norms.append(Vector3(-cos(a2), -sin(a2), 0.78).normalized())
	cols.append(c2)

static func _build_crater_res() -> void:
	_crater_mesh = _build_crater_mesh()
	_crater_mat = StandardMaterial3D.new()
	_crater_mat.vertex_color_use_as_albedo = true
	# matte raw meat, not chrome: a glossy specular here turns the whole bowl
	# into a white sheet under the sun and stops reading as a hole
	_crater_mat.roughness = 0.68
	_crater_mat.metallic_specular = 0.18
	_crater_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_chip_sphere = SphereMesh.new()
	_chip_sphere.radius = 0.5
	_chip_sphere.height = 0.9
	_chip_sphere.radial_segments = 6
	_chip_sphere.rings = 3
	_chip_bone = CylinderMesh.new()
	_chip_bone.height = 1.0
	_chip_bone.top_radius = 0.16
	_chip_bone.bottom_radius = 0.22
	_chip_bone.radial_segments = 5
	_chip_bone.rings = 1
	_chip_bone_mat = StandardMaterial3D.new()
	_chip_bone_mat.albedo_color = Color(0.87, 0.81, 0.71)
	_chip_bone_mat.roughness = 0.55
	_chip_fat_mat = StandardMaterial3D.new()
	_chip_fat_mat.albedo_color = Color(0.8, 0.66, 0.44)
	_chip_fat_mat.roughness = 0.42

## A round that passes through leaves a wider, raggeder hole on the far side.
## The far surface is found by shooting a ray back at the body from outside it,
## so the hole sits on the actual mesh instead of being guessed from a fixed
## offset, and a thin limb or a glancing hit simply produces no exit wound.
func _add_exit_wound(body: RigidBody3D, entry_pos: Vector3, dir: Vector3, dmg: float) -> void:
	if dmg < 18.0 or not is_inside_tree():
		return
	var d := dir.normalized()
	if d.length() < 0.001:
		return
	var space := get_world_3d().direct_space_state
	if space == null:
		return
	var from := entry_pos + d * 0.8
	var q := PhysicsRayQueryParameters3D.create(from, from - d * 1.6)
	var hit := space.intersect_ray(q)
	if hit.is_empty() or hit.get("collider") != body:
		return
	_add_wound(body, hit["position"], -d, dmg, false, 1.35)

## Painted once and shared by every body: a dark puncture, a ragged rim of
## raw meat, then a blood soak that fades to nothing at the edge.
static func _make_wound_texture(variant := 0) -> ImageTexture:
	var size := 64
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	var half := size * 0.5
	# each variant tears differently: the count, phase and depth of the lobes
	# that make the edge ragged, and how big the puncture sits in its rim
	var v := variant % WOUND_VARIANTS
	var lobe_a: int = [5, 7, 4, 9, 11, 6][v]
	var lobe_b: int = [11, 8, 13, 6, 5, 15][v]
	var phase: float = [1.7, 0.4, 2.9, 3.8, 0.9, 2.2][v]
	var rag_amt: float = [0.055, 0.085, 0.045, 0.10, 0.12, 0.07][v]
	var hole_k: float = [0.21, 0.16, 0.25, 0.13, 0.29, 0.18][v]
	for y in size:
		for x in size:
			var p := Vector2(float(x) - half + 0.5, float(y) - half + 0.5) / half
			var d := p.length()
			var a := p.angle()
			# torn edges are never clean circles
			# a torn edge is a couple of soft lobes plus fine chatter, never a
			# clean star; the fine term keeps the rim from looking stamped
			var rag: float = 1.0 + rag_amt * sin(a * lobe_a) + rag_amt * 0.55 * sin(a * lobe_b + phase) + 0.028 * sin(a * 23.0 + phase * 1.7)
			var hole := hole_k * rag
			var rim := 0.33 * rag
			var soak := 0.68 * rag
			var col := Color(0.0, 0.0, 0.0, 0.0)
			if d < hole:
				var k: float = d / maxf(hole, 0.001)
				col = Color(0.012, 0.003, 0.003, 1.0).lerp(Color(0.09, 0.010, 0.010, 1.0), k)
			elif d < rim:
				var k: float = (d - hole) / maxf(rim - hole, 0.001)
				col = Color(0.40, 0.062, 0.055, 1.0).lerp(Color(0.17, 0.012, 0.012, 1.0), k)
			elif d < soak:
				var k: float = (d - rim) / maxf(soak - rim, 0.001)
				col = Color(0.25, 0.013, 0.013, 0.9 * (1.0 - k * k))
			img.set_pixel(x, y, col)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

func _on_part_destroyed(pname: String, world_pos: Vector3, dir: Vector3, dmg: float = 30.0) -> void:
	part_destroyed[pname] = true
	match pname:
		"head":
			var neck_pos: Vector3 = parts["torso"].global_transform * (part_defs["head"].pivot - part_defs["torso"].pos)
			_collapse(dir, world_pos, dmg, pname)
			_sever(pname, dir, 1.0)
			if gfx != null:
				gfx.on_destroyed(pname, world_pos, dir, dmg)
				if gfx.gore != null:
					gfx.gore.spurt(neck_pos, Vector3.UP + dir * 0.2, 1.45, self)
					gfx.gore.spurt(neck_pos, Vector3.UP * 0.8 - dir * 0.3, 0.85, self)
		"torso":
			if gfx != null:
				gfx.on_destroyed(pname, world_pos, dir, dmg)
			_collapse(dir, world_pos, dmg, pname)
		"pelvis":
			if gfx != null:
				gfx.on_destroyed(pname, world_pos, dir, dmg)
			_collapse(dir, world_pos, dmg, pname)
		_:
			if pname.begins_with("shin") or pname.begins_with("foot"):
				can_get_up = false
			if pname.begins_with("thigh"):
				_collapse(dir, world_pos, dmg, pname)
			_sever(pname, dir, 1.0)
			if gfx != null:
				gfx.on_destroyed(pname, world_pos, dir, dmg)

func _group_of(pname: String) -> Array:
	# pname plus all still-attached descendants
	var out: Array = [pname]
	var i := 0
	while i < out.size():
		var n: String = out[i]
		if children_of.has(n):
			for c in children_of[n]:
				if not part_detached[c] and not out.has(c):
					out.append(c)
		i += 1
	return out

func _sever(pname: String, dir: Vector3, push: float) -> void:
	if part_detached[pname]:
		return
	var group := _group_of(pname)
	var parent: String = part_defs[pname].parent
	if joints.has(pname):
		var j: Joint3D = joints[pname]
		joints.erase(pname)
		j.queue_free()
	for n in group:
		part_detached[n] = true
		anim.missing[n] = true
		var b: RigidBody3D = parts[n]
		var lv := Vector3.ZERO
		if b.freeze:
			lv = _anim_velocity(n)[0]
		else:
			lv = b.linear_velocity
		# a severed piece no longer follows the body around
		b.top_level = true
		b.freeze = false
		b.sleeping = false
		b.linear_velocity = lv + dir.normalized() * push * 0.8 + Vector3(randf_range(-0.2, 0.2), 0.3, randf_range(-0.2, 0.2))
		b.angular_velocity = Vector3(randf_range(-4, 4), randf_range(-2, 2), randf_range(-4, 4))
	# the stump bleeds hard
	if parent != "" and parts.has(parent) and not part_detached.get(parent, true):
		var pb: RigidBody3D = parts[parent]
		var stump_l: Vector3 = part_defs[pname].pivot - part_defs[parent].pos
		var stump_w: Vector3 = pb.global_transform * stump_l
		# a severed artery: it pumps with the heartbeat out of the stump
		_bleeds.append({"part": parent, "local": pb.to_local(stump_w),
			"rate": 0.022 * float(traits.bleed) * bleed_mult, "tau": 30.0, "artery": true,
			"out": stump_l.normalized() if stump_l.length() > 0.01 else Vector3.UP, "pumps": 7})
		if gfx != null:
			gfx.on_sever(parent, pname, stump_w)
	# the stump and the severed piece start out touching: let them separate
	if parent != "" and parts.has(parent):
		parts[pname].add_collision_exception_with(parts[parent])
	_fx().play("squelch", -2.0, 0.7)
	if not dead and pname != "head":
		var what := "ARM" if (pname.begins_with("upper") or pname.begins_with("fore") or pname.begins_with("hand")) else "LEG"
		gore_event.emit(what + " SEVERED", "still alive")

func _collapse(dir: Vector3, world_pos := Vector3.ZERO, dmg := 40.0, pname := "", bled := false) -> void:
	if not dead:
		dead = true
		if Time.get_ticks_msec() - _last_blast_ms < 400:
			death_reason = "BLOWN APART"
		elif pname == "head":
			death_reason = "HEADSHOT"
		elif bled:
			death_reason = "BLED OUT"
		elif pname == "torso" or pname == "pelvis":
			death_reason = "TORSO DESTROYED"
		elif pname.begins_with("thigh"):
			death_reason = "LEG BLOWN OFF"
		else:
			death_reason = "KILLED"
		if ai != null:
			ai._release()
		if audio != null:
			audio.death()
		died.emit(self)
		gore_event.emit(death_reason, "")
		AI.report_casualty(global_position, true)
	anim.reset_motion()
	anim.clear_injuries()
	var was_physical := ragdoll and state != "getup"
	_leave_floor_motion()
	state = "dead"
	out_cold = false
	_out_cold_t = 0.0
	_face_t = 0.0
	_set_face("dead")
	# the face is covered in blood when it goes
	if gfx != null and parts.has("head") and not part_detached.get("head", true):
		var hb: RigidBody3D = parts["head"]
		var hs: Vector3 = part_defs["head"].size
		gfx.paint("head", hb.global_transform * Vector3(0.0, 0.02 * hs.y, -hs.z * 0.42), hs.x * 0.8, 0.65, 0.15)
	_death_kind = "head" if pname == "head" else "body"
	if not was_physical:
		_go_physical()
	else:
		_phys_t = 0.0
	var d := dir.normalized() if dir.length() > 0.01 else -global_transform.basis.z
	if pname != "" and parts.has(pname) and not part_detached[pname]:
		_bullet_push(parts[pname], world_pos, d, dmg)
	if _death_kind == "head":
		# the head snaps with the round, the body just drops where it stands
		if parts.has("torso") and not part_detached["torso"]:
			var tb: Basis = parts["torso"].global_transform.basis
			# a body is never perfectly balanced: a small random pitch and a
			# sideways lean decide which way it finally slumps
			parts["torso"].angular_velocity += tb.x * randf_range(-0.6, 0.6) + tb.z * randf_range(-1.1, 1.1)
	elif bled:
		# bled out: the legs fold and the body tips the way it leans
		if not was_physical:
			_nudge_upper(d, 0.3, Vector3.ZERO)
		_fx().play("thud", -6.0, 0.6)
		_fx().slam.emit(global_position + Vector3.UP * 1.2, 0.3)
		return
	elif not was_physical:
		# a fatal body hit: the chest is driven back and the body folds
		_nudge_upper(d, 0.7, Vector3.ZERO)
	_break_apart(d, pname, dmg)
	_fx().play("squelch", 0.0, 0.8)
	_fx().play("thud", -3.0, 0.55)
	_fx().slowmo(0.24, 0.85, 0.05)
	_fx().slam.emit(global_position + Vector3.UP * 1.2, 0.45)

## Heavy kills come apart: a vital blast severs major limbs so the corpse
## ends as a heap of parts instead of one intact ragdoll.
func _break_apart(dir: Vector3, pname: String, dmg: float) -> void:
	var vital := pname in ["head", "torso", "pelvis"]
	var big := dmg >= 95.0
	if not vital and not big:
		return
	var count := 1
	if pname in ["torso", "pelvis"]:
		count = 3 if (big or dmg >= 80.0 or rng.randf() < 0.55) else 2
	elif pname == "head":
		count = 2 if rng.randf() < 0.35 else 1
	var pool := ["thigh_l", "thigh_r", "upperarm_l", "upperarm_r"]
	var done := 0
	var guard := 0
	while done < count and guard < 8 and not pool.is_empty():
		guard += 1
		var idx := rng.randi() % pool.size()
		var pick: String = pool[idx]
		pool.remove_at(idx)
		if pick == pname or part_detached.get(pick, true) or part_destroyed.get(pick, false):
			continue
		if part_detached.get(String(part_defs[pick].parent), true):
			continue
		var pd := dir + Vector3(rng.randf_range(-0.35, 0.35), rng.randf_range(0.05, 0.4), rng.randf_range(-0.35, 0.35))
		_sever(pick, pd.normalized(), 1.6 + rng.randf_range(0.0, 0.8))
		done += 1

extends Resource
## Retargeted animation clips baked from the Quaternius Universal Animation
## Library (CC0) onto the 15-part Rthro rig (scripts/dummy/rig.gd).
##
## Each clip stores dense frames at FPS in a PackedFloat32Array. One frame is
## FRAME_FLOATS floats:
##   [0..2]  root_pos  Vector3   pelvis offset from the rig hip centre (person space)
##   [3..6]  root      Quaternion pelvis rotation (person space)
##   [7..]   14 quaternions for BONES in order (joint-local rotations)
## Person space matches scripts/dummy/rig.gd: character faces -Z, Y up, feet on y=0.
## Source clips and their license live in res://assets/ual/.

const FPS := 30.0
const FRAME_FLOATS := 63
const BONES := [
	"torso", "head",
	"upperarm_l", "forearm_l", "hand_l",
	"upperarm_r", "forearm_r", "hand_r",
	"thigh_l", "shin_l", "foot_l",
	"thigh_r", "shin_r", "foot_r",
]

@export var clips: Dictionary = {}

func has_clip(clip_name: String) -> bool:
	return clips.has(clip_name)

func clip_names() -> Array:
	return clips.keys()

func clip_duration(clip_name: String) -> float:
	var clip: Dictionary = clips.get(clip_name, {})
	return float(clip.get("duration", 0.0))

func clip_loop(clip_name: String) -> bool:
	var clip: Dictionary = clips.get(clip_name, {})
	return bool(clip.get("loop", false))

## Interpolated pose for `clip_name` at `time` (seconds). Looping clips wrap;
## one-shot clips clamp to their ends. Returns a Rig pose dictionary:
## {"root_pos": Vector3, "root": Quaternion, "q": {part: Quaternion}}.
func sample(clip_name: String, time: float) -> Dictionary:
	var pose := {"root_pos": Vector3.ZERO, "root": Quaternion.IDENTITY, "q": {}}
	if not clips.has(clip_name):
		return pose
	var clip: Dictionary = clips[clip_name]
	var frames: PackedFloat32Array = clip["frames"]
	var count := int(frames.size() / FRAME_FLOATS)
	if count <= 0:
		return pose
	var dur := float(clip["duration"])
	var looped := bool(clip.get("loop", false))
	var t := fposmod(time, dur) if looped else clampf(time, 0.0, dur)
	var ft := t * FPS
	var i0 := int(floor(ft))
	var w := ft - float(i0)
	if looped:
		i0 = posmod(i0, count)
	else:
		i0 = clampi(i0, 0, count - 1)
		if i0 >= count - 1:
			w = 0.0
		i0 = mini(i0, count - 1)
	var i1 := (i0 + 1) % count if looped else mini(i0 + 1, count - 1)
	var a := i0 * FRAME_FLOATS
	var b := i1 * FRAME_FLOATS
	pose.root_pos = Vector3(frames[a], frames[a + 1], frames[a + 2]).lerp(
		Vector3(frames[b], frames[b + 1], frames[b + 2]), w)
	pose.root = _slerp(
		Quaternion(frames[a + 3], frames[a + 4], frames[a + 5], frames[a + 6]),
		Quaternion(frames[b + 3], frames[b + 4], frames[b + 5], frames[b + 6]),
		w)
	for j in BONES.size():
		var off := 7 + j * 4
		pose.q[BONES[j]] = _slerp(
			Quaternion(frames[a + off], frames[a + off + 1], frames[a + off + 2], frames[a + off + 3]),
			Quaternion(frames[b + off], frames[b + off + 1], frames[b + off + 2], frames[b + off + 3]),
			w)
	return pose

static func _slerp(a: Quaternion, b: Quaternion, t: float) -> Quaternion:
	if a.dot(b) < 0.0:
		b = -b
	return a.slerp(b, clampf(t, 0.0, 1.0)).normalized()

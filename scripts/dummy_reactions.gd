extends Node
## Mohdk Sandbox: deterministic procedural reaction planner.
## Attach as a child of a person (or use the static API) and call react() from
## the damage pipeline. Does not replace the existing physics or ragdoll
## controller: ReactionController turns these plans into muscle torques.
##
## 12 scenarios are hand-authored tracks (see docs/reaction_quality_review.md).
## The remaining 528 combinations are generated procedurally from the shared
## family formulas and are NOT hand-reviewed animations.
class_name DummyReactions

const Joints := preload("res://scripts/body_joints.gd")

signal reaction_requested(plan: Dictionary)

const PARTS := ["head", "torso", "pelvis", "upperarm_l", "upperarm_r", "forearm_l", "forearm_r", "hand_l", "hand_r", "thigh_l", "thigh_r", "shin_l", "shin_r", "foot_l", "foot_r"]
const INTENSITIES := ["light", "medium", "heavy", "critical"]
const DIRECTIONS := ["front", "back", "side"]
const STYLES := ["flinch", "guard", "recover"]
const DURATION := {"light": 0.70, "medium": 0.85, "heavy": 0.95, "critical": 1.0}

const DESIGNED_IDS := [
	"upperarm_l:light:front:flinch",
	"upperarm_r:heavy:side:guard",
	"forearm_l:medium:front:guard",
	"hand_r:light:side:recover",
	"torso:medium:front:flinch",
	"torso:heavy:back:flinch",
	"pelvis:medium:side:recover",
	"head:light:front:flinch",
	"thigh_l:medium:front:flinch",
	"shin_r:heavy:side:guard",
	"foot_l:light:front:recover",
	"head:critical:back:guard",
]

const UPPER := ["torso", "head", "upperarm_l", "forearm_l", "hand_l", "upperarm_r", "forearm_r", "hand_r"]
const WITH_PELVIS := ["pelvis", "torso", "head", "upperarm_l", "forearm_l", "hand_l", "upperarm_r", "forearm_r", "hand_r"]
const LEFT_LEG := ["pelvis", "torso", "head", "upperarm_l", "forearm_l", "hand_l", "upperarm_r", "forearm_r", "hand_r", "thigh_l", "shin_l", "foot_l"]
const RIGHT_LEG := ["pelvis", "torso", "head", "upperarm_l", "forearm_l", "hand_l", "upperarm_r", "forearm_r", "hand_r", "thigh_r", "shin_r", "foot_r"]

# Tracks are local joint rotations in DEGREES relative to the standing rest
# pose, keyed by time in seconds: [t, Vector3(pitch_x, twist_y, roll_z)].
# Axes: +X torso/head leans backward (+Z), hanging limb swings forward (-Z);
# +Y turns toward the dummy's right; +Z leans the top toward its right (-X).
# Left side of the body is +X. Every track ends at the rest pose.
const DESIGNED := {
	"upperarm_l:light:front:flinch": {
		"duration": 0.72,
		"parts": UPPER,
		"injury": {"kind": "arm_l", "severity": 0.0, "duration": 0.0},
		"tracks": {
			"upperarm_l": [[0.0, Vector3(0, 0, 0)], [0.06, Vector3(-14, 0, 7)], [0.18, Vector3(-8, 0, 4)], [0.38, Vector3(3, 0, -1)], [0.72, Vector3(0, 0, 0)]],
			"forearm_l": [[0.0, Vector3(0, 0, 0)], [0.09, Vector3(22, 0, 0)], [0.24, Vector3(8, 0, 0)], [0.44, Vector3(-3, 0, 0)], [0.72, Vector3(0, 0, 0)]],
			"hand_l": [[0.0, Vector3(0, 0, 0)], [0.11, Vector3(-8, 0, 4)], [0.26, Vector3(0, 0, 0)], [0.72, Vector3(0, 0, 0)]],
			"torso": [[0.0, Vector3(0, 0, 0)], [0.07, Vector3(-1.2, -2.5, 1.0)], [0.22, Vector3(0.8, -1.2, 0.5)], [0.42, Vector3(-0.3, 0.8, -0.3)], [0.72, Vector3(0, 0, 0)]],
			"head": [[0.0, Vector3(0, 0, 0)], [0.10, Vector3(0, 0, 0)], [0.22, Vector3(-6, 3, 0)], [0.42, Vector3(2, 1, 0)], [0.72, Vector3(0, 0, 0)]],
			"upperarm_r": [[0.0, Vector3(0, 0, 0)], [0.12, Vector3(3, 0, -2)], [0.30, Vector3(1, 0, -1)], [0.72, Vector3(0, 0, 0)]],
			"forearm_r": [[0.0, Vector3(0, 0, 0)], [0.14, Vector3(8, 0, 0)], [0.34, Vector3(0, 0, 0)], [0.72, Vector3(0, 0, 0)]],
		},
	},
	"upperarm_r:heavy:side:guard": {
		"duration": 1.15,
		"parts": UPPER,
		"injury": {"kind": "arm_r", "severity": 0.75, "duration": 8.0},
		"tracks": {
			"upperarm_r": [[0.0, Vector3(0, 0, 0)], [0.08, Vector3(8, 0, 26)], [0.20, Vector3(14, 0, 14)], [0.45, Vector3(10, 0, 6)], [0.95, Vector3(0, 0, 0)]],
			"forearm_r": [[0.0, Vector3(0, 0, 0)], [0.10, Vector3(65, 0, 0)], [0.25, Vector3(86, 0, 0)], [0.55, Vector3(65, 0, 0)], [0.95, Vector3(0, 0, 0)]],
			"hand_r": [[0.0, Vector3(0, 0, 0)], [0.12, Vector3(18, 0, 0)], [0.30, Vector3(28, 0, 0)], [0.60, Vector3(14, 0, 0)], [0.95, Vector3(0, 0, 0)]],
			"torso": [[0.0, Vector3(0, 0, 0)], [0.08, Vector3(2, 4, -8)], [0.22, Vector3(4, -2, -5)], [0.48, Vector3(-2, 1, 2)], [0.95, Vector3(0, 0, 0)]],
			"head": [[0.0, Vector3(0, 0, 0)], [0.11, Vector3(0, 0, 0)], [0.23, Vector3(4, 6, -6)], [0.45, Vector3(2, 2, -1)], [0.95, Vector3(0, 0, 0)]],
			"upperarm_l": [[0.0, Vector3(0, 0, 0)], [0.14, Vector3(14, 0, -8)], [0.28, Vector3(30, -10, -34)], [0.55, Vector3(28, -8, -30)], [0.80, Vector3(8, 0, -6)], [0.95, Vector3(0, 0, 0)]],
			"forearm_l": [[0.0, Vector3(0, 0, 0)], [0.16, Vector3(20, 0, 0)], [0.32, Vector3(80, 0, 0)], [0.58, Vector3(70, 0, 0)], [0.82, Vector3(16, 0, 0)], [0.95, Vector3(0, 0, 0)]],
			"hand_l": [[0.0, Vector3(0, 0, 0)], [0.20, Vector3(0, 0, 0)], [0.34, Vector3(18, 0, 0)], [0.60, Vector3(14, 0, 0)], [0.95, Vector3(0, 0, 0)]],
		},
	},
	"forearm_l:medium:front:guard": {
		"duration": 0.86,
		"parts": UPPER,
		"injury": {"kind": "arm_l", "severity": 0.7, "duration": 7.0},
		"tracks": {
			"upperarm_l": [[0.0, Vector3(0, 0, 0)], [0.06, Vector3(-8, 0, -4)], [0.16, Vector3(18, 0, -10)], [0.42, Vector3(14, 0, -8)], [0.86, Vector3(0, 0, 0)]],
			"forearm_l": [[0.0, Vector3(0, 0, 0)], [0.08, Vector3(42, 0, 0)], [0.22, Vector3(92, 0, 0)], [0.50, Vector3(80, 0, 0)], [0.86, Vector3(0, 0, 0)]],
			"hand_l": [[0.0, Vector3(0, 0, 0)], [0.14, Vector3(8, 0, 0)], [0.30, Vector3(14, 0, 0)], [0.86, Vector3(0, 0, 0)]],
			"upperarm_r": [[0.0, Vector3(0, 0, 0)], [0.14, Vector3(14, 0, 4)], [0.30, Vector3(32, 0, 18)], [0.58, Vector3(28, 0, 15)], [0.86, Vector3(0, 0, 0)]],
			"forearm_r": [[0.0, Vector3(0, 0, 0)], [0.16, Vector3(12, 0, 0)], [0.32, Vector3(78, 0, 0)], [0.60, Vector3(68, 0, 0)], [0.86, Vector3(0, 0, 0)]],
			"hand_r": [[0.0, Vector3(0, 0, 0)], [0.22, Vector3(0, 0, 0)], [0.36, Vector3(15, 0, 0)], [0.62, Vector3(10, 0, 0)], [0.86, Vector3(0, 0, 0)]],
			"torso": [[0.0, Vector3(0, 0, 0)], [0.07, Vector3(-3, -3, 1)], [0.24, Vector3(-5, -4, 2)], [0.52, Vector3(-3, -2, 1)], [0.86, Vector3(0, 0, 0)]],
			"head": [[0.0, Vector3(0, 0, 0)], [0.12, Vector3(0, 0, 0)], [0.26, Vector3(-8, -5, 0)], [0.50, Vector3(-5, -2, 0)], [0.86, Vector3(0, 0, 0)]],
		},
	},
	"hand_r:light:side:recover": {
		"duration": 0.66,
		"parts": UPPER,
		"injury": {"kind": "arm_r", "severity": 0.25, "duration": 3.0},
		"tracks": {
			"hand_r": [[0.0, Vector3(0, 0, 0)], [0.06, Vector3(10, 0, 16)], [0.20, Vector3(-4, 8, 4)], [0.38, Vector3(2, -2, 0)], [0.66, Vector3(0, 0, 0)]],
			"forearm_r": [[0.0, Vector3(0, 0, 0)], [0.08, Vector3(26, 0, 0)], [0.20, Vector3(14, 0, 0)], [0.38, Vector3(4, 0, 0)], [0.66, Vector3(0, 0, 0)]],
			"upperarm_r": [[0.0, Vector3(0, 0, 0)], [0.06, Vector3(-4, 0, 4)], [0.18, Vector3(2, 0, 1)], [0.40, Vector3(-1, 0, 0)], [0.66, Vector3(0, 0, 0)]],
			"torso": [[0.0, Vector3(0, 0, 0)], [0.07, Vector3(0.6, 1.2, -0.8)], [0.22, Vector3(-0.4, -0.5, 0.4)], [0.66, Vector3(0, 0, 0)]],
			"head": [[0.0, Vector3(0, 0, 0)], [0.12, Vector3(0, 0, 0)], [0.24, Vector3(2, 2, 0)], [0.66, Vector3(0, 0, 0)]],
			"upperarm_l": [[0.0, Vector3(0, 0, 0)], [0.10, Vector3(2, 0, 2)], [0.30, Vector3(0, 0, 0)], [0.66, Vector3(0, 0, 0)]],
		},
	},
	"torso:medium:front:flinch": {
		"duration": 0.82,
		"parts": UPPER,
		"injury": {"kind": "torso", "severity": 0.5, "duration": 6.0},
		"tracks": {
			"torso": [[0.0, Vector3(0, 0, 0)], [0.07, Vector3(14, 3, 0)], [0.20, Vector3(10, 1.5, 0)], [0.42, Vector3(-3, -0.5, 0)], [0.82, Vector3(0, 0, 0)]],
			"head": [[0.0, Vector3(0, 0, 0)], [0.10, Vector3(0, 0, 0)], [0.18, Vector3(10, 2, 0)], [0.36, Vector3(-4, 0.5, 0)], [0.82, Vector3(0, 0, 0)]],
			"upperarm_l": [[0.0, Vector3(0, 0, 0)], [0.10, Vector3(12, 0, 6)], [0.26, Vector3(6, 0, 2)], [0.48, Vector3(-2, 0, -1)], [0.82, Vector3(0, 0, 0)]],
			"upperarm_r": [[0.0, Vector3(0, 0, 0)], [0.10, Vector3(12, 0, -6)], [0.26, Vector3(6, 0, -2)], [0.48, Vector3(-2, 0, 1)], [0.82, Vector3(0, 0, 0)]],
			"forearm_l": [[0.0, Vector3(0, 0, 0)], [0.12, Vector3(18, 0, 0)], [0.30, Vector3(8, 0, 0)], [0.82, Vector3(0, 0, 0)]],
			"forearm_r": [[0.0, Vector3(0, 0, 0)], [0.12, Vector3(18, 0, 0)], [0.30, Vector3(8, 0, 0)], [0.82, Vector3(0, 0, 0)]],
		},
	},
	"torso:heavy:back:flinch": {
		"duration": 0.95,
		"parts": UPPER,
		"injury": {"kind": "torso", "severity": 0.85, "duration": 9.0},
		"tracks": {
			"torso": [[0.0, Vector3(0, 0, 0)], [0.08, Vector3(-18, 0, 2)], [0.22, Vector3(-14, 0, 1)], [0.46, Vector3(4, 0, -0.5)], [0.95, Vector3(0, 0, 0)]],
			"head": [[0.0, Vector3(0, 0, 0)], [0.12, Vector3(0, 0, 0)], [0.22, Vector3(6, 0, 0)], [0.36, Vector3(0, 0, 0)], [0.50, Vector3(-5, 0, 0)], [0.95, Vector3(0, 0, 0)]],
			"upperarm_l": [[0.0, Vector3(0, 0, 0)], [0.10, Vector3(10, 0, 4)], [0.26, Vector3(26, 0, -8)], [0.52, Vector3(18, 0, -6)], [0.95, Vector3(0, 0, 0)]],
			"upperarm_r": [[0.0, Vector3(0, 0, 0)], [0.10, Vector3(10, 0, -4)], [0.26, Vector3(26, 0, 8)], [0.52, Vector3(18, 0, 6)], [0.95, Vector3(0, 0, 0)]],
			"forearm_l": [[0.0, Vector3(0, 0, 0)], [0.16, Vector3(20, 0, 0)], [0.32, Vector3(55, 0, 0)], [0.58, Vector3(42, 0, 0)], [0.95, Vector3(0, 0, 0)]],
			"forearm_r": [[0.0, Vector3(0, 0, 0)], [0.16, Vector3(20, 0, 0)], [0.32, Vector3(55, 0, 0)], [0.58, Vector3(42, 0, 0)], [0.95, Vector3(0, 0, 0)]],
			"hand_l": [[0.0, Vector3(0, 0, 0)], [0.34, Vector3(10, 0, 0)], [0.60, Vector3(6, 0, 0)], [0.95, Vector3(0, 0, 0)]],
			"hand_r": [[0.0, Vector3(0, 0, 0)], [0.34, Vector3(10, 0, 0)], [0.60, Vector3(6, 0, 0)], [0.95, Vector3(0, 0, 0)]],
		},
	},
	"pelvis:medium:side:recover": {
		"duration": 0.88,
		"parts": WITH_PELVIS,
		"injury": {"kind": "pelvis", "severity": 0.5, "duration": 6.0},
		"tracks": {
			"pelvis": [[0.0, Vector3(0, 0, 0)], [0.07, Vector3(0, 3, 8)], [0.22, Vector3(0, 1, 5)], [0.46, Vector3(0, -1, -2)], [0.88, Vector3(0, 0, 0)]],
			"torso": [[0.0, Vector3(0, 0, 0)], [0.10, Vector3(-3, -4, -9)], [0.28, Vector3(-2, -2, -5)], [0.52, Vector3(1, 0.5, 2)], [0.88, Vector3(0, 0, 0)]],
			"head": [[0.0, Vector3(0, 0, 0)], [0.14, Vector3(0, 0, 0)], [0.26, Vector3(3, -3, -4)], [0.50, Vector3(1, -1, -1)], [0.88, Vector3(0, 0, 0)]],
			"upperarm_l": [[0.0, Vector3(0, 0, 0)], [0.12, Vector3(-2, 0, 14)], [0.30, Vector3(2, 0, 8)], [0.55, Vector3(0, 0, -1)], [0.88, Vector3(0, 0, 0)]],
			"upperarm_r": [[0.0, Vector3(0, 0, 0)], [0.12, Vector3(-2, 0, -12)], [0.30, Vector3(2, 0, -7)], [0.55, Vector3(0, 0, 1)], [0.88, Vector3(0, 0, 0)]],
			"forearm_l": [[0.0, Vector3(0, 0, 0)], [0.15, Vector3(15, 0, 0)], [0.35, Vector3(8, 0, 0)], [0.88, Vector3(0, 0, 0)]],
			"forearm_r": [[0.0, Vector3(0, 0, 0)], [0.15, Vector3(15, 0, 0)], [0.35, Vector3(8, 0, 0)], [0.88, Vector3(0, 0, 0)]],
		},
	},
	"head:light:front:flinch": {
		"duration": 0.66,
		"parts": UPPER,
		"injury": {"kind": "head", "severity": 0.2, "duration": 3.0},
		"tracks": {
			"head": [[0.0, Vector3(0, 0, 0)], [0.05, Vector3(9, 0, 0)], [0.16, Vector3(5, 1, 0)], [0.32, Vector3(-2, 0, 0)], [0.66, Vector3(0, 0, 0)]],
			"torso": [[0.0, Vector3(0, 0, 0)], [0.08, Vector3(1.8, 0.5, 0)], [0.22, Vector3(0.8, 0, 0)], [0.42, Vector3(-0.8, 0, 0)], [0.66, Vector3(0, 0, 0)]],
			"upperarm_l": [[0.0, Vector3(0, 0, 0)], [0.13, Vector3(3, 0, 2)], [0.32, Vector3(1, 0, 0)], [0.66, Vector3(0, 0, 0)]],
			"upperarm_r": [[0.0, Vector3(0, 0, 0)], [0.13, Vector3(3, 0, -2)], [0.32, Vector3(1, 0, 0)], [0.66, Vector3(0, 0, 0)]],
			"forearm_l": [[0.0, Vector3(0, 0, 0)], [0.15, Vector3(6, 0, 0)], [0.34, Vector3(0, 0, 0)], [0.66, Vector3(0, 0, 0)]],
			"forearm_r": [[0.0, Vector3(0, 0, 0)], [0.15, Vector3(6, 0, 0)], [0.34, Vector3(0, 0, 0)], [0.66, Vector3(0, 0, 0)]],
		},
	},
	"thigh_l:medium:front:flinch": {
		"duration": 0.86,
		"parts": LEFT_LEG,
		"injury": {"kind": "leg_l", "severity": 0.75, "duration": 8.0},
		"tracks": {
			"thigh_l": [[0.0, Vector3(0, 0, 0)], [0.06, Vector3(-12, 0, 2)], [0.20, Vector3(-6, 0, 0)], [0.42, Vector3(3, 0, 0)], [0.86, Vector3(0, 0, 0)]],
			"shin_l": [[0.0, Vector3(0, 0, 0)], [0.10, Vector3(-22, 0, 0)], [0.26, Vector3(-12, 0, 0)], [0.50, Vector3(3, 0, 0)], [0.86, Vector3(0, 0, 0)]],
			"foot_l": [[0.0, Vector3(0, 0, 0)], [0.14, Vector3(12, 0, 0)], [0.30, Vector3(6, 0, 0)], [0.86, Vector3(0, 0, 0)]],
			"pelvis": [[0.0, Vector3(0, 0, 0)], [0.09, Vector3(-3, 1, 4)], [0.25, Vector3(-2, 0, 2)], [0.48, Vector3(1, 0, -1)], [0.86, Vector3(0, 0, 0)]],
			"torso": [[0.0, Vector3(0, 0, 0)], [0.08, Vector3(-5, -2, 5)], [0.24, Vector3(-3, -1, 3)], [0.50, Vector3(1, 1, -1)], [0.86, Vector3(0, 0, 0)]],
			"head": [[0.0, Vector3(0, 0, 0)], [0.13, Vector3(0, 0, 0)], [0.24, Vector3(-2, -2, 2)], [0.50, Vector3(1, 0, -0.5)], [0.86, Vector3(0, 0, 0)]],
			"upperarm_l": [[0.0, Vector3(0, 0, 0)], [0.12, Vector3(-3, 0, 12)], [0.32, Vector3(1, 0, 5)], [0.86, Vector3(0, 0, 0)]],
			"upperarm_r": [[0.0, Vector3(0, 0, 0)], [0.13, Vector3(-2, 0, -9)], [0.32, Vector3(1, 0, -4)], [0.86, Vector3(0, 0, 0)]],
			"forearm_l": [[0.0, Vector3(0, 0, 0)], [0.16, Vector3(14, 0, 0)], [0.36, Vector3(6, 0, 0)], [0.86, Vector3(0, 0, 0)]],
			"forearm_r": [[0.0, Vector3(0, 0, 0)], [0.16, Vector3(14, 0, 0)], [0.36, Vector3(6, 0, 0)], [0.86, Vector3(0, 0, 0)]],
		},
	},
	"shin_r:heavy:side:guard": {
		"duration": 1.15,
		"parts": RIGHT_LEG,
		"injury": {"kind": "leg_r", "severity": 0.85, "duration": 9.0},
		"tracks": {
			"thigh_r": [[0.0, Vector3(0, 0, 0)], [0.09, Vector3(18, 0, 0)], [0.24, Vector3(10, 0, 0)], [0.45, Vector3(22, 0, 0)], [0.66, Vector3(6, 0, 0)], [0.95, Vector3(0, 0, 0)]],
			"shin_r": [[0.0, Vector3(0, 0, 0)], [0.08, Vector3(-38, 0, 0)], [0.22, Vector3(-28, 0, 0)], [0.42, Vector3(-34, 0, 0)], [0.62, Vector3(-12, 0, 0)], [0.95, Vector3(0, 0, 0)]],
			"foot_r": [[0.0, Vector3(0, 0, 0)], [0.12, Vector3(-12, 0, 0)], [0.42, Vector3(-15, 0, 0)], [0.70, Vector3(4, 0, 0)], [0.95, Vector3(0, 0, 0)]],
			"pelvis": [[0.0, Vector3(0, 0, 0)], [0.08, Vector3(-4, 1, -5)], [0.26, Vector3(-3, 0, -3)], [0.50, Vector3(2, -1, 1)], [0.95, Vector3(0, 0, 0)]],
			"torso": [[0.0, Vector3(0, 0, 0)], [0.09, Vector3(-12, -4, -6)], [0.26, Vector3(-9, -3, -4)], [0.50, Vector3(3, 1, 1)], [0.95, Vector3(0, 0, 0)]],
			"head": [[0.0, Vector3(0, 0, 0)], [0.14, Vector3(0, 0, 0)], [0.26, Vector3(-4, -4, -3)], [0.52, Vector3(2, 1, 0)], [0.95, Vector3(0, 0, 0)]],
			"upperarm_l": [[0.0, Vector3(0, 0, 0)], [0.12, Vector3(20, 0, -5)], [0.28, Vector3(28, 0, -8)], [0.56, Vector3(20, 0, -5)], [0.95, Vector3(0, 0, 0)]],
			"upperarm_r": [[0.0, Vector3(0, 0, 0)], [0.12, Vector3(20, 0, 5)], [0.28, Vector3(28, 0, 8)], [0.56, Vector3(20, 0, 5)], [0.95, Vector3(0, 0, 0)]],
			"forearm_l": [[0.0, Vector3(0, 0, 0)], [0.16, Vector3(35, 0, 0)], [0.32, Vector3(78, 0, 0)], [0.60, Vector3(62, 0, 0)], [0.95, Vector3(0, 0, 0)]],
			"forearm_r": [[0.0, Vector3(0, 0, 0)], [0.16, Vector3(35, 0, 0)], [0.32, Vector3(78, 0, 0)], [0.60, Vector3(62, 0, 0)], [0.95, Vector3(0, 0, 0)]],
			"hand_l": [[0.0, Vector3(0, 0, 0)], [0.34, Vector3(10, 0, 0)], [0.60, Vector3(8, 0, 0)], [0.95, Vector3(0, 0, 0)]],
			"hand_r": [[0.0, Vector3(0, 0, 0)], [0.34, Vector3(10, 0, 0)], [0.60, Vector3(8, 0, 0)], [0.95, Vector3(0, 0, 0)]],
		},
	},
	"foot_l:light:front:recover": {
		"duration": 0.74,
		"parts": LEFT_LEG,
		"injury": {"kind": "leg_l", "severity": 0.25, "duration": 3.0},
		"tracks": {
			"foot_l": [[0.0, Vector3(0, 0, 0)], [0.06, Vector3(-8, 0, 0)], [0.16, Vector3(-14, 0, 0)], [0.34, Vector3(-6, 0, 0)], [0.50, Vector3(2, 0, 0)], [0.74, Vector3(0, 0, 0)]],
			"shin_l": [[0.0, Vector3(0, 0, 0)], [0.07, Vector3(-14, 0, 0)], [0.20, Vector3(-24, 0, 0)], [0.40, Vector3(-10, 0, 0)], [0.56, Vector3(2, 0, 0)], [0.74, Vector3(0, 0, 0)]],
			"thigh_l": [[0.0, Vector3(0, 0, 0)], [0.09, Vector3(6, 0, 0)], [0.22, Vector3(14, 0, 0)], [0.42, Vector3(6, 0, 0)], [0.58, Vector3(-1, 0, 0)], [0.74, Vector3(0, 0, 0)]],
			"pelvis": [[0.0, Vector3(0, 0, 0)], [0.08, Vector3(0, 0, 2)], [0.24, Vector3(0, 0, 3)], [0.46, Vector3(0, 0, -1)], [0.74, Vector3(0, 0, 0)]],
			"torso": [[0.0, Vector3(0, 0, 0)], [0.09, Vector3(-2, 1, -2)], [0.26, Vector3(-1, 0, -1.5)], [0.50, Vector3(0.5, 0, 0.5)], [0.74, Vector3(0, 0, 0)]],
			"head": [[0.0, Vector3(0, 0, 0)], [0.14, Vector3(0, 0, 0)], [0.26, Vector3(-2, 0, -1)], [0.74, Vector3(0, 0, 0)]],
			"upperarm_l": [[0.0, Vector3(0, 0, 0)], [0.12, Vector3(3, 0, 5)], [0.30, Vector3(1, 0, 2)], [0.74, Vector3(0, 0, 0)]],
			"upperarm_r": [[0.0, Vector3(0, 0, 0)], [0.13, Vector3(3, 0, -5)], [0.30, Vector3(1, 0, -2)], [0.74, Vector3(0, 0, 0)]],
			"forearm_l": [[0.0, Vector3(0, 0, 0)], [0.15, Vector3(8, 0, 0)], [0.34, Vector3(0, 0, 0)], [0.74, Vector3(0, 0, 0)]],
			"forearm_r": [[0.0, Vector3(0, 0, 0)], [0.15, Vector3(8, 0, 0)], [0.34, Vector3(0, 0, 0)], [0.74, Vector3(0, 0, 0)]],
		},
	},
	"head:critical:back:guard": {
		"duration": 0.95,
		"parts": UPPER,
		"ragdoll_priority": true,
		"injury": {"kind": "head", "severity": 1.0, "duration": 12.0},
		"tracks": {
			"head": [[0.0, Vector3(0, 0, 0)], [0.06, Vector3(-14, 0, 0)], [0.95, Vector3(0, 0, 0)]],
			"torso": [[0.0, Vector3(0, 0, 0)], [0.08, Vector3(-6, 0, 0)], [0.95, Vector3(0, 0, 0)]],
		},
	},
}

var last_plan: Dictionary = {}
var elapsed := 0.0
var active := false

static func scenario_count() -> int:
	return PARTS.size() * INTENSITIES.size() * DIRECTIONS.size() * STYLES.size()

static func scenario_id(part: String, intensity: String, direction: String, style: String) -> String:
	return "%s:%s:%s:%s" % [part, intensity, direction, style]

static func has_designed(id: String) -> bool:
	return DESIGNED.has(id)

static func designed_ids() -> Array:
	return DESIGNED_IDS.duplicate()

static func classify_intensity(damage: float) -> String:
	if damage < 12.0:
		return "light"
	if damage < 30.0:
		return "medium"
	if damage < 65.0:
		return "heavy"
	return "critical"

static func classify_direction(local_hit: Vector3) -> String:
	if absf(local_hit.x) > absf(local_hit.z):
		return "side"
	return "front" if local_hit.z < 0.0 else "back"

static func _tracked_parts(tracks: Dictionary) -> Array:
	var out: Array = []
	for k in tracks:
		if not out.has(k):
			out.append(k)
	return out

# Compress only the recovery tail of each track so the limb is back at rest
# slightly before the nominal end, giving physically damped settling time
# inside the planned duration without changing impact timing.
static func _lead_recovery(raw: Dictionary, dur: float) -> Dictionary:
	var lead: float = clampf(dur * 0.16, 0.08, 0.16)
	var out := {}
	for k in raw:
		var keys: Array = raw[k]
		if keys.size() < 2:
			out[k] = keys.duplicate(true)
			continue
		var peak := 0
		var peak_len := -1.0
		for i in range(keys.size()):
			var v: Vector3 = keys[i][1]
			var l: float = v.length()
			if l > peak_len:
				peak_len = l
				peak = i
		var last_t: float = float(keys[keys.size() - 1][0])
		var new_last: float = maxf(float(keys[peak][0]) + 0.05, dur - lead)
		var pk_t: float = float(keys[peak][0])
		var span: float = maxf(last_t - pk_t, 0.001)
		var scale: float = (new_last - pk_t) / span
		var nk: Array = []
		for i in range(keys.size()):
			var kt: float = float(keys[i][0])
			if i > peak:
				kt = pk_t + (kt - pk_t) * scale
			nk.append([kt, keys[i][1]])
		out[k] = nk
	return out

## Keep every authored key inside the joint's anatomical range. A plan that
## asks for a rotation the body does not have would be silently truncated by
## the animator's clamp, so the motion that plays would not be the motion that
## was authored. Clamping here keeps the two identical and keeps the library
## honest. The pelvis is the root rotation, not a joint, so it is left alone.
static func _fit_tracks(tracks: Dictionary) -> Dictionary:
	var out := {}
	for n in tracks:
		var keys: Array = tracks[n]
		var copy: Array = []
		if n != "pelvis" and (Joints.RANGES.has(n) or Joints.HINGES.has(n)):
			var lim: Array = Joints.limits_for(n)
			for k in keys:
				var v: Vector3 = k[1]
				copy.append([k[0], Vector3(
					clampf(v.x, lim[0], lim[1]),
					clampf(v.y, lim[2], lim[3]),
					clampf(v.z, lim[4], lim[5]))])
		else:
			for k in keys:
				copy.append([k[0], k[1]])
		out[n] = copy
	return out

## Peak angular speed in the opening quarter second, in degrees per second.
## Damage should scale how fast the body is hit, not only how far it ends up,
## so hand-authored plans are held to the same onset the procedural ladder
## produces for their intensity.
static func _onset_speed(tracks: Dictionary, window := 0.25) -> float:
	var dt := 1.0 / 120.0
	var prev := {}
	var best := 0.0
	var t := 0.0
	while t <= window:
		for n in tracks:
			var v: Vector3 = sample_tracks(tracks, t, n)
			if prev.has(n):
				best = maxf(best, (v - (prev[n] as Vector3)).length() / dt)
			prev[n] = v
		t += dt
	return best

## Largest authored rotation in a plan, in degrees. Used to compare how much
## a plan actually moves the body.
static func _track_peak(tracks: Dictionary) -> float:
	var best := 0.0
	for n in tracks:
		for key in tracks[n]:
			var v: Vector3 = key[1]
			best = maxf(best, maxf(absf(v.x), maxf(absf(v.y), absf(v.z))))
	return best

static func _assemble(id: String, part: String, intensity: String, direction: String, style: String, src: Dictionary, procedural: bool) -> Dictionary:
	var tracks: Dictionary = src.get("tracks", {})
	var parts: Array = src.get("parts", _tracked_parts(tracks)).duplicate()
	var dur: float = float(src.get("duration", DURATION.get(intensity, 0.85)))
	if not procedural:
		tracks = _lead_recovery(tracks, dur)
	tracks = _fit_tracks(tracks)
	if not procedural:
		# Keep the hand-authored shape and timing, but never let a designed
		# plan out-swing the procedural plans around it for the same body
		# part: a light hit must not throw the body further than a heavy one.
		# Only shrinking is allowed, so nothing gets louder than it was.
		var ref: Dictionary = build_plan(part, intensity, direction, style, true)
		if not ref.is_empty():
			var want: float = _track_peak(ref.get("tracks", {}))
			var have: float = _track_peak(tracks)
			if have > 0.01 and want > 0.01 and have > want:
				var k_scale: float = want / have
				for n in tracks:
					var scaled: Array = []
					for key in tracks[n]:
						scaled.append([key[0], Vector3(key[1]) * k_scale])
					tracks[n] = scaled
			# Same idea for how fast the body is hit: a heavy hand-authored
			# reaction that eases in slower than a medium one reads backwards.
			# Playing it faster keeps the authored shape and timing order, it
			# just hits harder, which is what more damage should feel like.
			var want_speed: float = _onset_speed(ref.get("tracks", {}))
			var have_speed: float = _onset_speed(tracks)
			if have_speed > 0.01 and want_speed > 0.01 and have_speed < want_speed:
				var k_time: float = maxf(have_speed / want_speed, 0.45)
				for n in tracks:
					var faster: Array = []
					for key in tracks[n]:
						faster.append([float(key[0]) * k_time, key[1]])
					tracks[n] = faster
	for k in tracks:
		if not parts.has(k):
			parts.append(k)
	return {
		"id": id, "part": part, "intensity": intensity, "direction": direction, "style": style,
		"duration": dur, "parts": parts, "tracks": tracks,
		"injury": src.get("injury", {}).duplicate(),
		"ragdoll_priority": bool(src.get("ragdoll_priority", false)),
		"procedural": procedural,
		"strength": float(src.get("strength", 1.0)),
		"pose_targets": src.get("pose_targets", {}),
		"hold_injured_limb": bool(src.get("hold_injured_limb", false)),
		"balance_step": bool(src.get("balance_step", false)),
		"brace": bool(src.get("brace", false)),
	}

static func build_plan(part: String, intensity: String, direction: String, style: String, force_procedural: bool = false) -> Dictionary:
	if not PARTS.has(part) or not INTENSITIES.has(intensity) or not DIRECTIONS.has(direction) or not STYLES.has(style):
		return {}
	var id := scenario_id(part, intensity, direction, style)
	if DESIGNED.has(id) and not force_procedural:
		return _assemble(id, part, intensity, direction, style, DESIGNED[id], false)
	# Procedural fallback: same family formulas as before, shaped into an
	# impact / guard / settle timeline. Not hand-tuned or visually approved.
	var level: int = INTENSITIES.find(intensity)
	var strength: float = [0.18, 0.38, 0.68, 1.0][level]
	var side := -1.0 if part.ends_with("_l") else 1.0
	var is_arm: bool = part.begins_with("upperarm") or part.begins_with("forearm") or part.begins_with("hand")
	var is_leg: bool = part.begins_with("thigh") or part.begins_with("shin") or part.begins_with("foot")
	var primary: String = "torso" if part == "pelvis" else part
	var targets := {}
	if is_arm:
		# Elbows only fold forward, so a hit on a forearm curls the arm in
		# instead of trying to bend the joint backwards (which the old sign
		# did, and the clamp then flattened the whole response).
		var arm_base := primary.get_slice("_", 0)
		var arm_side := primary.get_slice("_", 1)
		if arm_base == "forearm":
			targets[primary] = Vector3(0.55 * strength, 0.0, 0.0)
			targets["upperarm_" + arm_side] = Vector3(-0.28 * strength, 0.0, side * 0.22 * strength)
		elif arm_base == "hand":
			targets[primary] = Vector3(-0.35 * strength, 0.0, side * 0.20 * strength)
		else:
			targets[primary] = Vector3(-0.45 * strength, 0.0, side * 0.35 * strength)
		targets["torso"] = Vector3(0.10 * strength, 0.0, -side * 0.10 * strength)
		if style == "guard":
			# The elbows only bend one way (+X). A guard folds the hurt arm in
			# over the wound and brings the other hand across to it; authoring
			# the elbows the other way just got clamped flat and did nothing.
			var sg := 1.0 if side < 0.0 else -1.0        # +1 on the left side
			var hurt := "l" if side < 0.0 else "r"
			var other := "r" if side < 0.0 else "l"
			targets["forearm_" + hurt] = Vector3(0.95 + 0.45 * strength, 0.0, 0.0)
			targets["upperarm_" + hurt] = Vector3(0.18 + 0.10 * strength, 0.0, -sg * 0.16)
			targets["forearm_" + other] = Vector3(1.00 + 0.55 * strength, 0.0, 0.0)
			targets["upperarm_" + other] = Vector3(0.38 + 0.22 * strength, -sg * 0.22, -sg * 0.20)
			targets["head"] = Vector3(-0.10 * strength, -sg * 0.16 * strength, 0.0)
	elif is_leg:
		# Knees are one-way too: a hit folds the knee (negative X) and the hip
		# gives a little, rather than driving the shin through the joint.
		var leg_base := primary.get_slice("_", 0)
		var leg_side := primary.get_slice("_", 1)
		if leg_base == "shin":
			targets[primary] = Vector3(-0.45 * strength, 0.0, side * 0.10 * strength)
			targets["thigh_" + leg_side] = Vector3(0.22 * strength, 0.0, 0.0)
		elif leg_base == "foot":
			targets[primary] = Vector3(-0.30 * strength, 0.0, side * 0.10 * strength)
		else:
			targets[primary] = Vector3(0.30 * strength, 0.0, side * 0.12 * strength)
		targets["torso"] = Vector3(0.18 * strength, 0.0, -side * 0.15 * strength)
	elif primary == "head":
		# A hit on the head used to be overwritten by the generic head
		# follow-through below, which left it a small nod the wrong way. The
		# head is light and on the end of the spine, so it snaps.
		targets["head"] = Vector3(0.30 * strength, 0.0, side * 0.10 * strength)
		targets["torso"] = Vector3(0.12 * strength, 0.0, 0.0)
	else:
		targets[primary] = Vector3(0.28 * strength, 0.0, side * 0.08 * strength)
		targets["head"] = Vector3(-0.12 * strength, 0.0, 0.0)
	if direction == "back":
		for key in targets:
			var v: Vector3 = targets[key]
			targets[key] = Vector3(-v.x, v.y, v.z)
		# A hinge cannot reverse: hit from behind, the elbow still folds and
		# the knee still bends, just less, because the joint blocks the limb
		# and the shoulder, hip and torso take the rest of the impact.
		for key in targets:
			var v2: Vector3 = targets[key]
			if key.begins_with("forearm"):
				targets[key] = Vector3(0.7 * absf(v2.x), v2.y, v2.z)
			elif key.begins_with("shin"):
				targets[key] = Vector3(-0.7 * absf(v2.x), v2.y, v2.z)
	elif direction == "side":
		targets["torso"] = Vector3(0.0, side * 0.18 * strength, side * 0.22 * strength)
	if style == "recover":
		strength *= 0.45
		for key in targets:
			targets[key] = targets[key] * 0.45
	var dur: float = float(DURATION.get(intensity, 0.85))
	var tracks := {}
	# Impact timing by style. Flinch and guard whip with the hit: the struck
	# part arrives in 70 ms and swings back through a counter-motion. Recover
	# is a braced body absorbing the hit, so it arrives later, rounds over and
	# settles without overshoot. Otherwise recover was just a quieter flinch,
	# the same animation scaled down.
	var swing := -0.36
	var t_imp := 0.07
	var t_mid := 0.24
	if style == "recover":
		swing = 0.0
		t_imp = 0.15
		t_mid = 0.40
	elif style == "guard":
		# a hard hit snaps the guard up; a graze brings it up lazily. Without
		# this the protective pose arrived in 70 ms at every severity, so a
		# light hit moved as fast as a heavy one.
		t_imp += (1.0 - clampf(strength, 0.0, 1.0)) * 0.06
	for key in targets:
		var deg: Vector3 = targets[key] * (180.0 / PI)
		var sway: Vector3 = deg * 2.4
		if is_zero_approx(swing):
			tracks[key] = [[0.0, Vector3.ZERO], [t_imp, deg], [t_mid, deg * 0.55], [dur, Vector3.ZERO]]
		else:
			tracks[key] = [[0.0, Vector3.ZERO], [t_imp, deg], [t_mid, deg * 0.55], [0.46, -sway * 0.15], [dur, Vector3.ZERO]]
	# Secondary motion: torso counter-sway and delayed head follow-through.
	# Their timing rides on the same impact clock as the struck part, so a
	# braced recover doesn't whip its trunk before the limb it is protecting.
	var t_trunk: float = t_imp * 1.7
	var t_trunk2: float = t_mid * 1.3
	var t_trunk3: float = minf(0.55, dur * 0.85)
	var t_head: float = t_imp * 1.85
	var t_head2: float = t_mid * 1.1
	var t_head3: float = minf(0.50, dur * 0.8)
	if not tracks.has("torso") and primary != "torso":
		var d: Vector3 = targets.get(primary, Vector3.ZERO) * (180.0 / PI)
		tracks["torso"] = [[0.0, Vector3.ZERO], [t_trunk, -d * 0.18], [t_trunk2, -d * 0.08], [t_trunk3, d * 0.05], [dur, Vector3.ZERO]]
	if not tracks.has("head") and primary != "head":
		var d2: Vector3 = targets.get(primary, Vector3.ZERO) * (180.0 / PI)
		var hd: Vector3 = Vector3(-d2.x * 0.35, -d2.y * 0.2, -d2.z * 0.2)
		tracks["head"] = [[0.0, Vector3.ZERO], [t_head, Vector3.ZERO], [t_head2, hd], [t_head3, hd * 0.3], [dur, Vector3.ZERO]]
	# opposite-side protective reach for guard style on a limb
	if style == "guard":
		var arm_name: String = "upperarm_r" if part.ends_with("_l") else "upperarm_l"
		if not targets.has(arm_name):
			var mirror := -1.0 if arm_name.ends_with("_l") else 1.0
			var g: Vector3 = Vector3(0.30, 0.0, mirror * 0.25) * (180.0 / PI) * strength
			tracks[arm_name] = [[0.0, Vector3.ZERO], [0.16, Vector3.ZERO], [0.34, g], [0.62, g * 0.75], [dur, Vector3.ZERO]]
		var fore_name: String = "forearm_r" if part.ends_with("_l") else "forearm_l"
		if not tracks.has(fore_name):
			tracks[fore_name] = [[0.0, Vector3.ZERO], [0.18, Vector3.ZERO], [0.36, Vector3(55.0 * strength, 0, 0)], [0.64, Vector3(42.0 * strength, 0, 0)], [dur, Vector3.ZERO]]
	var parts_out: Array = []
	for k in tracks:
		if not parts_out.has(k):
			parts_out.append(k)
	var injury := {}
	if not is_leg and not is_arm and primary == "torso":
		injury = {"kind": "torso", "severity": 0.35 * strength / 0.68, "duration": 4.0}
	elif part.begins_with("hand") or part.begins_with("foot"):
		injury = {"kind": ("arm_" if part.ends_with("_l") else "arm_r") if part.begins_with("hand") else ("leg_l" if part.ends_with("_l") else "leg_r"), "severity": 0.25, "duration": 3.0}
	elif is_arm:
		injury = {"kind": "arm_l" if part.ends_with("_l") else "arm_r", "severity": 0.55 * strength / 0.68, "duration": 5.0}
	elif is_leg:
		injury = {"kind": "leg_l" if part.ends_with("_l") else "leg_r", "severity": 0.65 * strength / 0.68, "duration": 6.0}
	var src := {
		"duration": dur, "parts": parts_out, "tracks": tracks, "injury": injury,
		"strength": strength, "pose_targets": targets,
		"hold_injured_limb": is_arm and style == "guard",
		"balance_step": is_leg and level >= 1,
		"brace": level >= 2 and style == "guard",
	}
	return _assemble(id, part, intensity, direction, style, src, true)

static func build_designed(id: String) -> Dictionary:
	var bits := id.split(":")
	if bits.size() != 4:
		return {}
	return build_plan(bits[0], bits[1], bits[2], bits[3])

static func sample_tracks(tracks: Dictionary, t: float, part: String) -> Vector3:
	if not tracks.has(part):
		return Vector3.ZERO
	var keys: Array = tracks[part]
	if keys.is_empty():
		return Vector3.ZERO
	var first: Array = keys[0]
	if t <= float(first[0]):
		return first[1]
	var prev_t: float = float(first[0])
	var prev_v: Vector3 = first[1]
	for i in range(1, keys.size()):
		var k: Array = keys[i]
		var kt: float = float(k[0])
		var kv: Vector3 = k[1]
		if t <= kt:
			var span: float = maxf(kt - prev_t, 0.0001)
			var u: float = clampf((t - prev_t) / span, 0.0, 1.0)
			u = u * u * (3.0 - 2.0 * u)
			return prev_v.lerp(kv, u)
		prev_t = kt
		prev_v = kv
	return prev_v

func react(part: String, damage: float, local_hit: Vector3, style: String = "flinch") -> Dictionary:
	var plan := build_plan(part, classify_intensity(maxf(damage, 0.0)), classify_direction(local_hit), style)
	if plan.is_empty():
		return {}
	last_plan = plan
	elapsed = 0.0
	active = true
	reaction_requested.emit(plan)
	return plan

func _physics_process(delta: float) -> void:
	if not active:
		return
	elapsed += maxf(delta, 0.0)
	if elapsed >= float(last_plan.duration):
		active = false

func blend_weight() -> float:
	if not active or last_plan.is_empty():
		return 0.0
	var t := clampf(elapsed / maxf(float(last_plan.duration), 0.001), 0.0, 1.0)
	return sin(PI * t) * float(last_plan.strength)

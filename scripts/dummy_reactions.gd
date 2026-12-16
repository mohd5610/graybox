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

static func _assemble(id: String, part: String, intensity: String, direction: String, style: String, src: Dictionary, procedural: bool) -> Dictionary:
	var tracks: Dictionary = src.get("tracks", {})
	var parts: Array = src.get("parts", _tracked_parts(tracks)).duplicate()
	var dur: float = float(src.get("duration", DURATION.get(intensity, 0.85)))
	if not procedural:
		tracks = _lead_recovery(tracks, dur)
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

static func build_plan(part: String, intensity: String, direction: String, style: String) -> Dictionary:
	if not PARTS.has(part) or not INTENSITIES.has(intensity) or not DIRECTIONS.has(direction) or not STYLES.has(style):
		return {}
	var id := scenario_id(part, intensity, direction, style)
	if DESIGNED.has(id):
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
		targets[primary] = Vector3(-0.45 * strength, 0.0, side * 0.35 * strength)
		targets["torso"] = Vector3(0.10 * strength, 0.0, -side * 0.10 * strength)
		if style == "guard":
			targets["forearm_l"] = Vector3(-0.65 * strength, 0.0, -0.15)
			targets["forearm_r"] = Vector3(-0.65 * strength, 0.0, 0.15)
	elif is_leg:
		targets[primary] = Vector3(0.30 * strength, 0.0, side * 0.12 * strength)
		targets["torso"] = Vector3(0.18 * strength, 0.0, -side * 0.15 * strength)
	else:
		targets[primary] = Vector3(0.28 * strength, 0.0, side * 0.08 * strength)
		targets["head"] = Vector3(-0.12 * strength, 0.0, 0.0)
	if direction == "back":
		for key in targets:
			var v: Vector3 = targets[key]
			targets[key] = Vector3(-v.x, v.y, v.z)
	elif direction == "side":
		targets["torso"] = Vector3(0.0, side * 0.18 * strength, side * 0.22 * strength)
	if style == "recover":
		strength *= 0.45
		for key in targets:
			targets[key] = targets[key] * 0.45
	var dur: float = float(DURATION.get(intensity, 0.85))
	var tracks := {}
	for key in targets:
		var deg: Vector3 = targets[key] * (180.0 / PI)
		var sway: Vector3 = deg * 2.4
		tracks[key] = [[0.0, Vector3.ZERO], [0.07, deg], [0.24, deg * 0.55], [0.46, -sway * 0.15], [dur, Vector3.ZERO]]
	# secondary: torso counter-sway and delayed head follow-through
	if not tracks.has("torso") and primary != "torso":
		var d: Vector3 = targets.get(primary, Vector3.ZERO) * (180.0 / PI)
		tracks["torso"] = [[0.0, Vector3.ZERO], [0.12, -d * 0.18], [0.32, -d * 0.08], [0.55, d * 0.05], [dur, Vector3.ZERO]]
	if not tracks.has("head") and primary != "head":
		var d2: Vector3 = targets.get(primary, Vector3.ZERO) * (180.0 / PI)
		var hd: Vector3 = Vector3(-d2.x * 0.35, -d2.y * 0.2, -d2.z * 0.2)
		tracks["head"] = [[0.0, Vector3.ZERO], [0.13, Vector3.ZERO], [0.26, hd], [0.50, hd * 0.3], [dur, Vector3.ZERO]]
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

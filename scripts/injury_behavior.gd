extends RefCounted
## Decision layer for an injured, living dummy. It does not move physics bodies.
## Feed the output into the existing reaction controller / active-ragdoll gait.
class_name InjuryBehavior

const STAGGER := "stagger"
const PROTECT := "protect"
const FLEE := "flee"
const BRACE := "brace"
const DOWN := "down"
const DEAD := "dead"
const RECOVER := "recover"
const NORMAL := "normal"

var phase: String = NORMAL
var injured_part: String = ""
var severity: float = 0.0
var threat_world: Vector3 = Vector3.ZERO
var time_in_phase: float = 0.0
var time_since_hit: float = 0.0
var seed_value: int = 0

func on_hit(part: String, damage: float, source_world: Vector3, seed: int = 0) -> void:
	injured_part = part
	severity = clampf(damage / 70.0, 0.0, 1.0)
	threat_world = source_world
	seed_value = seed
	time_since_hit = 0.0
	_set_phase(STAGGER)

func _set_phase(next_phase: String) -> void:
	if phase != next_phase:
		phase = next_phase
		time_in_phase = 0.0

func step(delta: float, alive: bool, grounded: bool, balance: float, threat_visible: bool, can_move: bool) -> Dictionary:
	var dt: float = clampf(delta, 0.0, 0.05)
	time_in_phase += dt
	time_since_hit += dt
	if not alive:
		_set_phase(DEAD)
	elif not grounded:
		_set_phase(DOWN)
	elif balance < 0.35:
		_set_phase(BRACE)
	elif phase == DOWN or phase == BRACE:
		_set_phase(RECOVER)
	elif phase == STAGGER and time_in_phase >= 0.35:
		_set_phase(PROTECT)
	elif phase == PROTECT and time_in_phase >= 0.45 and threat_visible and can_move:
		_set_phase(FLEE)
	elif phase == RECOVER and time_in_phase >= 0.6:
		_set_phase(PROTECT if severity >= 0.2 else NORMAL)
	elif phase == FLEE and (not threat_visible or not can_move):
		_set_phase(PROTECT)
	var arm_hit: bool = injured_part.begins_with("upperarm") or injured_part.begins_with("forearm") or injured_part.begins_with("hand")
	var side: String = "l" if injured_part.ends_with("_l") else "r"
	var opposite: String = "r" if side == "l" else "l"
	var protective: bool = phase == PROTECT or phase == FLEE
	var gait: float = 1.0
	if injured_part.begins_with("thigh") or injured_part.begins_with("shin") or injured_part.begins_with("foot"):
		gait = clampf(1.0 - severity * 0.65, 0.25, 1.0)
	return {
		"phase": phase,
		"hold_injured_arm": arm_hit and protective,
		"support_hand": "hand_" + opposite if arm_hit and protective else "",
		"wound_part": injured_part if arm_hit and protective else "",
		"run_away": phase == FLEE,
		"brace": phase == BRACE,
		"recover": phase == RECOVER,
		"gait_scale": gait,
		"muscle_scale": clampf(1.0 - severity * 0.35, 0.5, 1.0),
		"threat_world": threat_world,
	}

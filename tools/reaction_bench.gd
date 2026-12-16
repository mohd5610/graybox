extends SceneTree
## Run: godot --headless --path . -s res://tools/reaction_bench.gd
const Reactions = preload("res://scripts/dummy_reactions.gd")

func _initialize() -> void:
	var ids := {}
	var bad := 0
	for part in Reactions.PARTS:
		for intensity in Reactions.INTENSITIES:
			for direction in Reactions.DIRECTIONS:
				for style in Reactions.STYLES:
					var p: Dictionary = Reactions.build_plan(part, intensity, direction, style)
					if p.is_empty() or ids.has(p.get("id", "")) or float(p.get("duration", 0.0)) <= 0.0:
						bad += 1
					else:
						ids[p.id] = true
	var expected := Reactions.scenario_count()
	print("REACTION_BENCH cases=%d expected=%d invalid=%d" % [ids.size(), expected, bad])
	quit(0 if bad == 0 and ids.size() == expected and expected >= 500 else 1)

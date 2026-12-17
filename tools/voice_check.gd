extends Node3D
## Voice bank check: proves the synthesised sounds are real audio with the
## right shape, not silent buffers or clipped noise.
##
##   godot --headless --path . res://tools/voice_check.tscn
##
## For every sound it reports duration, peak and RMS, then checks:
##   * the buffer is not silent and not clipped
##   * the duration matches the design
##   * relative loudness makes sense (scream louder than a pant)
##   * the pitch variants really differ (low variant is longer period)
## It also writes WAVs to /tmp/voice/ so a spectrogram can be inspected.

const Bank := preload("res://scripts/voice_bank.gd")
const OUT := "/tmp/voice/"

var fails := 0

func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(OUT)
	call_deferred("_run")

func _check(cond: bool, label: String) -> void:
	if cond:
		print("PASS  " + label)
	else:
		fails += 1
		print("FAIL  " + label)

func _run() -> void:
	var t0 := Time.get_ticks_usec()
	var stats := {}
	for name in Bank.NAMES:
		for v in 3:
			var d: Dictionary = Bank.describe(name, v)
			stats[name + "|" + str(v)] = d
			Bank.stream(name, v).save_to_wav(OUT + name + "_v" + str(v) + ".wav")
	var ms := (Time.get_ticks_usec() - t0) / 1000.0
	print("SYNTH  %d buffers in %.1f ms (%.2f ms each)" % [stats.size(), ms, ms / float(stats.size())])

	print("%-12s %7s %7s %7s %7s" % ["sound", "sec", "peak", "rms", "zero%"])
	for name in Bank.NAMES:
		var d: Dictionary = stats[name + "|1"]
		print("%-12s %7.3f %7.3f %7.3f %6.1f%%" % [name, d.seconds, d.peak, d.rms, _silent_pct(name, 1)])

	# every sound has to be audible and clean
	for name in Bank.NAMES:
		var d: Dictionary = stats[name + "|1"]
		_check(d.rms > 0.02, "%s has energy (rms %.3f)" % [name, d.rms])
		_check(d.peak <= 1.0 and d.peak > 0.25, "%s peaks in range (%.2f)" % [name, d.peak])

	# designed durations
	_check(absf(float(stats["grunt|1"].seconds) - 0.30) < 0.02, "grunt is a short 0.30 s")
	_check(float(stats["scream|1"].seconds) > 0.8, "scream lasts over 0.8 s")
	_check(float(stats["step|1"].seconds) < 0.2, "footstep is short")

	# a scream has to be louder than a tired pant
	_check(float(stats["scream|1"].rms) > float(stats["pant|1"].rms), "scream carries further than a pant")
	# gasps are mostly breath, so they are quieter than a grunt
	_check(float(stats["gasp|1"].rms) < float(stats["grunt|1"].rms), "gasp is softer than a grunt")

	# variants must actually differ: pitch shows up as zero-crossing rate
	var zl := _zcr("grunt", 0)
	var zh := _zcr("grunt", 2)
	_check(zh > zl * 1.15, "high voice grunt crosses zero faster than low (%.0f vs %.0f/s)" % [zh, zl])
	_check(Bank.cached_count() == Bank.NAMES.size() * 3, "all %d buffers cached" % (Bank.NAMES.size() * 3))

	# body audio mapping sanity: this is the table person.gd relies on
	_check(_has_all(), "every sound person.gd asks for exists")

	print("VOICE_CHECK %s (%d fails)" % ["PASS" if fails == 0 else "FAIL", fails])
	get_tree().quit(0 if fails == 0 else 1)

func _has_all() -> bool:
	for n in ["grunt", "scream", "gasp", "pant", "rattle", "effort", "shout", "step", "step_blood"]:
		if not Bank.NAMES.has(n):
			return false
	return true

func _zcr(name: String, v: int) -> float:
	var st := Bank.stream(name, v)
	var data: PackedByteArray = st.data
	var n := data.size() / 2
	var last := 0.0
	var cross := 0
	for i in n:
		var x := float(data.decode_s16(i * 2))
		if (x >= 0.0) != (last >= 0.0):
			cross += 1
		last = x
	return float(cross) / (float(n) / float(Bank.SR))

func _silent_pct(name: String, v: int) -> float:
	var st := Bank.stream(name, v)
	var data: PackedByteArray = st.data
	var n := data.size() / 2
	var q := 0
	for i in n:
		if absf(float(data.decode_s16(i * 2))) < 200.0:
			q += 1
	return 100.0 * float(q) / float(maxi(n, 1))

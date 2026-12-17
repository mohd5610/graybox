extends RefCounted
## Procedural human voice and body sounds, synthesised once and cached.
##
## Everything here is generated from scratch at runtime: a glottal source
## (a sawtooth, whose 1/k harmonic rolloff is close to a real glottal pulse)
## driven through three resonant formant filters, with a pitch contour, an
## amplitude envelope, vibrato and breath noise. That is the classic
## source-filter model of the human tract, which is why a handful of numbers
## per sound is enough to read as a voice instead of a beep.
##
## Three pitch variants are cached (low, mid, high) so a crowd is not all the
## same person, and playback adds a small random pitch offset on top.
##
## Nothing here plays audio: body_audio.gd owns the players.

const SR := 22050

## Vowel formants: [frequency Hz, bandwidth Hz, gain]. The first two make the
## vowel identity ("ah" vs "uh" vs "eh"), the third adds presence.
const V_AH := [[730.0, 90.0, 1.0], [1090.0, 110.0, 0.62], [2440.0, 160.0, 0.28]]
const V_UH := [[520.0, 80.0, 1.0], [1300.0, 120.0, 0.55], [2400.0, 160.0, 0.22]]
const V_EH := [[600.0, 85.0, 1.0], [1800.0, 130.0, 0.58], [2500.0, 170.0, 0.26]]
const V_OH := [[500.0, 85.0, 1.0], [900.0, 110.0, 0.6], [2400.0, 160.0, 0.2]]

## Per-variant multipliers: [pitch, formant scale]. A smaller body is higher
## and its tract is shorter, so both move together.
const VARIANTS := [[0.84, 0.93], [1.0, 1.0], [1.17, 1.07]]

const NAMES := ["grunt", "scream", "gasp", "pant", "rattle", "effort", "shout", "step", "step_blood"]

static var _cache: Dictionary = {}

## Cached, ready-to-play stream. `variant` 0 low .. 2 high.
static func stream(name: String, variant := 1) -> AudioStreamWAV:
	var v := clampi(variant, 0, VARIANTS.size() - 1)
	var key := name + "|" + str(v)
	if _cache.has(key):
		return _cache[key]
	var s := _make(name, v)
	_cache[key] = s
	return s

static func cached_count() -> int:
	return _cache.size()

## Stats for the verification tool: duration, peak, rms of the buffer.
static func describe(name: String, variant := 1) -> Dictionary:
	var st := stream(name, variant)
	var data: PackedByteArray = st.data
	var n := data.size() / 2
	var peak := 0.0
	var sum := 0.0
	for i in n:
		var v := float(data.decode_s16(i * 2)) / 32768.0
		peak = maxf(peak, absf(v))
		sum += v * v
	return {"name": name, "variant": variant, "seconds": float(n) / float(SR),
		"peak": peak, "rms": sqrt(sum / float(maxi(n, 1))), "samples": n}

static func _make(name: String, v: int) -> AudioStreamWAV:
	var pitch: float = VARIANTS[v][0]
	var fs: float = VARIANTS[v][1]
	var buf: PackedFloat32Array
	match name:
		"grunt":
			# a short punched-out "uh": pitch sags, dies quickly
			buf = _voiced(0.30, 132.0 * pitch, 104.0 * pitch, _scale(V_UH, fs), 0.10, 0.0, 0.012, 1.9)
		"scream":
			# rises, breaks into a rasp, then falls away
			buf = _voiced(0.90, 190.0 * pitch, 240.0 * pitch, _scale(V_AH, fs), 0.26, 5.6, 0.02, 0.55, 0.78)
		"gasp":
			# a sharp intake: mostly breath, a little voice
			buf = _voiced(0.26, 210.0 * pitch, 300.0 * pitch, _scale(V_EH, fs), 0.72, 0.0, 0.01, 2.4, 0.35)
		"pant":
			# tired exhale, quieter and short
			buf = _voiced(0.22, 150.0 * pitch, 128.0 * pitch, _scale(V_UH, fs), 0.55, 0.0, 0.02, 1.6, 0.45)
		"rattle":
			# the throat gurgle at the end: low, wet, fluttering
			buf = _voiced(0.75, 96.0 * pitch, 74.0 * pitch, _scale(V_OH, fs), 0.42, 0.0, 0.03, 0.9, 0.9)
			_gurgle(buf, 23.0 + 5.0 * float(v))
		"effort":
			# pushing up off the floor: breathy, clipped
			buf = _voiced(0.26, 120.0 * pitch, 148.0 * pitch, _scale(V_UH, fs), 0.34, 0.0, 0.015, 1.4, 0.6)
		"shout":
			# "hey": a glottal stop then a falling call
			buf = _voiced(0.34, 178.0 * pitch, 150.0 * pitch, _scale(V_EH, fs), 0.16, 0.0, 0.008, 1.1, 0.7)
		"step":
			buf = _step(0.11, 0.0)
		"step_blood":
			buf = _step(0.15, 1.0)
		_:
			buf = PackedFloat32Array([0.0])
	return _to_wav(buf)

## Resonant formant bank scale (a shorter tract raises every formant).
static func _scale(form: Array, k: float) -> Array:
	var out := []
	for f in form:
		out.append([float(f[0]) * k, float(f[1]) * k, float(f[2])])
	return out

## Source-filter voice.
##   dur, f0 start/end, formants, noise amount, vibrato Hz,
##   attack s, decay exponent, release point (1.0 = decays from the start)
static func _voiced(dur: float, f0a: float, f0b: float, form: Array, noise: float,
		vib: float, attack: float, decay: float, release := 1.0) -> PackedFloat32Array:
	var n := int(dur * SR)
	var out := PackedFloat32Array()
	out.resize(n)
	# three formant resonators, unrolled: this loop runs per sample, so the
	# coefficients live in local floats instead of a dictionary or an array
	# A sawtooth loses 1/k of its amplitude on the k-th harmonic, so a formant
	# at 1300 Hz would sit far below one at 520 Hz even at equal filter gain.
	# Each formant is therefore scaled by the gain its resonator actually
	# delivers at its centre frequency, times that source rolloff, so the
	# levels below (F1, F2, F3) are the levels that come out of the mix.
	var f0m: float = (f0a + f0b) * 0.5
	var targets := [1.0, 0.5, 0.28]
	var c0: Array = _coeff(form[0])
	var c1: Array = _coeff(form[1])
	var c2: Array = _coeff(form[2])
	var a1a: float = c0[0]
	var a2a: float = c0[1]
	var b0a: float = c0[2]
	var ga: float = float(form[0][2]) * _source_comp(float(form[0][0]), f0m, targets[0])
	var a1b: float = c1[0]
	var a2b: float = c1[1]
	var b0b: float = c1[2]
	var gb: float = float(form[1][2]) * _source_comp(float(form[1][0]), f0m, targets[1])
	var a1c: float = c2[0]
	var a2c: float = c2[1]
	var b0c: float = c2[2]
	var gc: float = float(form[2][2]) * _source_comp(float(form[2][0]), f0m, targets[2])
	var ya1 := 0.0
	var ya2 := 0.0
	var yb1 := 0.0
	var yb2 := 0.0
	var yc1 := 0.0
	var yc2 := 0.0
	var x1 := 0.0
	var x2 := 0.0
	var rng := RandomNumberGenerator.new()
	rng.seed = 7717 + int(dur * 1000.0) + int(f0a)
	var ph := 0.0
	var vib_ph := 0.0
	var inv_n := 1.0 / float(n)
	# the envelope's slow part is evaluated every 32 samples and interpolated:
	# pow() per sample is what made the first version slow
	var env_c := _env_curve(n, decay, release)
	var blk := 0
	var env: float = env_c[0]
	var env_step: float = (env_c[1] - env_c[0]) / 32.0
	for i in n:
		var u := float(i) * inv_n
		var t := float(i) / float(SR)
		var f0 := f0a + (f0b - f0a) * u
		if vib > 0.0:
			vib_ph += vib / float(SR)
			f0 *= 1.0 + sin(TAU * vib_ph) * 0.028
		ph += f0 / float(SR)
		ph -= floorf(ph)
		# glottal source: sawtooth = all harmonics at 1/k, like a glottal pulse
		var src := 2.0 * ph - 1.0
		# parallel formant bank. Each section is a bandpass (zeros at DC and
		# Nyquist): a plain all-pole resonator would boost the fundamental by
		# as much as its own formant, which swamps the vowel.
		var two_back := x2          # x[n-2], shared: all sections see the same source
		var ya := b0a * (src - two_back) + a1a * ya1 + a2a * ya2
		ya2 = ya1
		ya1 = ya
		var yb := b0b * (src - two_back) + a1b * yb1 + a2b * yb2
		yb2 = yb1
		yb1 = yb
		var yc := b0c * (src - two_back) + a1c * yc1 + a2c * yc2
		yc2 = yc1
		yc1 = yc
		x2 = x1
		x1 = src
		var s := src * 0.07 + ya * ga + yb * gb + yc * gc
		s += rng.randf_range(-1.0, 1.0) * noise * 0.5
		# envelope: linear attack, then the interpolated curve
		var e: float = t / attack if t < attack else env
		out[i] = s * e
		env += env_step
		if i % 32 == 31:
			blk += 1
			var last := env_c.size() - 1
			env = env_c[mini(blk, last)]
			env_step = (env_c[mini(blk + 1, last)] - env) / 32.0
	_norm(out, 0.86)
	_fade(out, 0.004)
	return out

## The slowly varying part of the envelope, sampled every 32 samples.
static func _env_curve(n: int, decay: float, release: float) -> PackedFloat32Array:
	var m := n / 32 + 2
	var c := PackedFloat32Array()
	c.resize(m)
	for k in m:
		var u := clampf(float(k * 32) / float(n), 0.0, 1.0)
		var e := pow(clampf(1.0 - u, 0.0, 1.0), decay)
		if u > release:
			e *= pow(clampf((1.0 - u) / maxf(1.0 - release, 0.01), 0.0, 1.0), 1.2)
		c[k] = e
	return c

## Bandpass section: two zeros at DC and Nyquist, then the two poles of the
## formant. `b0` is normalised so the peak gain at the centre frequency is 1,
## which makes the mix levels below meaningful and keeps the fundamental out.
static func _coeff(f: Array) -> Array:
	var freq: float = f[0]
	var bw: float = f[1]
	var r: float = exp(-PI * bw / SR)
	var w: float = TAU * freq / SR
	var a1 := 2.0 * r * cos(w)
	var a2 := -r * r
	var den := sqrt(pow(1.0 - a1 * cos(w) - a2 * cos(2.0 * w), 2.0)
		+ pow(a1 * sin(w) + a2 * sin(2.0 * w), 2.0))
	var b0 := 2.0 * sin(w) / maxf(den, 1e-6)
	return [a1, a2, b0]

## The sawtooth leaves 1/k of its amplitude on the k-th harmonic, so a formant
## further up needs more gain to sit at its designed level.
static func _source_comp(freq: float, f0: float, target: float) -> float:
	return target / clampf(f0 / freq, 0.02, 1.0)

## Wet flutter for the death rattle: amplitude modulation plus a low wobble.
static func _gurgle(buf: PackedFloat32Array, hz: float) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 313
	var ph := 0.0
	var mod := 0.0
	for i in buf.size():
		var t := float(i) / float(SR)
		ph += (hz + sin(TAU * 1.7 * t) * 3.0) / SR
		var wob := 0.55 + 0.45 * sin(TAU * ph)
		mod = lerpf(mod, wob, 0.5)
		buf[i] = buf[i] * (0.35 + 0.65 * mod) + rng.randf_range(-1.0, 1.0) * 0.015 * mod

## Footstep: a low thump plus a scuff. `wet` 0..1 adds a squelch band.
static func _step(dur: float, wet: float) -> PackedFloat32Array:
	var n := int(dur * SR)
	var out := PackedFloat32Array()
	out.resize(n)
	var rng := RandomNumberGenerator.new()
	rng.seed = 4400 + int(wet * 100.0)
	var thump := 0.0
	var scuff := 0.0
	var squelch := 0.0
	for i in n:
		var t := float(i) / float(SR)
		var u := t / dur
		# heel thump: two decaying sines, the body landing then the floor
		thump = sin(TAU * lerpf(96.0, 52.0, u) * t) * exp(-t * 42.0) * 0.9
		# scuff: noise through a one pole low pass
		var nz := rng.randf_range(-1.0, 1.0)
		scuff = lerpf(scuff, nz, 0.22) * exp(-t * 26.0) * 0.5
		var s := thump + scuff
		if wet > 0.0:
			# squelch: hiss above the low thump, wobbling at ~31 Hz as the
			# foot breaks the surface of the blood
			var nz2 := rng.randf_range(-1.0, 1.0)
			squelch = lerpf(squelch, nz2, 0.35)
			var hiss := nz2 - squelch          # high pass: the wet part
			var wob := 0.6 + 0.4 * sin(TAU * 31.0 * t)
			s += hiss * wob * exp(-t * 18.0) * wet * 0.9
		out[i] = s
	_norm(out, 0.55)
	_fade(out, 0.003)
	return out

static func _norm(buf: PackedFloat32Array, peak: float) -> void:
	var m := 0.0
	for i in buf.size():
		m = maxf(m, absf(buf[i]))
	if m < 1e-6:
		return
	var k := peak / m
	for i in buf.size():
		buf[i] = buf[i] * k

static func _fade(buf: PackedFloat32Array, s: float) -> void:
	var n := mini(int(s * SR), buf.size() / 2)
	for i in n:
		var k := float(i) / float(maxi(n, 1))
		buf[i] = buf[i] * k
		buf[buf.size() - 1 - i] = buf[buf.size() - 1 - i] * k

static func _to_wav(buf: PackedFloat32Array) -> AudioStreamWAV:
	var data := PackedByteArray()
	data.resize(buf.size() * 2)
	for i in buf.size():
		data.encode_s16(i * 2, int(clampf(buf[i], -1.0, 1.0) * 32000.0))
	var st := AudioStreamWAV.new()
	st.format = AudioStreamWAV.FORMAT_16_BITS
	st.mix_rate = SR
	st.stereo = false
	st.data = data
	return st

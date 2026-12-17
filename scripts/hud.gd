extends Control
## The HUD: crosshair and hit / kill markers, weapon card (ammo pips, reload
## ring), weapon slots, population panel, kill feed, screen blood and the
## control hints. Everything is drawn in _draw (no scene).

var ammo := 30
var mag_size := 30
var reloading := false
var reload_frac := 1.0
var alive := 0
var down := 0
var in_cover := 0
var spread := 0.0
var hit_flash := 0.0
var kill_flash := 0.0
var hint_time := 20.0
var flying := false
var fly_speed := 10.0
var recording := false           # clip recording: no hints / fly banner
var weapon := "RIFLE"
var weapon_idx := 0
var ai_on := true
var gore_level := 1

const COL := Color(0.93, 0.95, 0.97, 0.94)
const DIM := Color(0.72, 0.76, 0.8, 0.7)
const RED := Color(0.94, 0.16, 0.14, 0.97)
const ACC := Color(0.98, 0.32, 0.24, 1.0)
const PANEL := Color(0.04, 0.05, 0.065, 0.58)
const PANEL_EDGE := Color(1, 1, 1, 0.07)
const SLOTS := ["RIFLE", "SHOTGUN", "GRENADE"]
const GORE_NAMES := ["LOW", "NORMAL", "EXTREME"]

var _feed: Array = []            # [{text, sub, t, col}]
var _splats: Array = []          # screen blood [{p, r, t, seed}]
var _box: StyleBoxFlat
var _rng := RandomNumberGenerator.new()

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_box = StyleBoxFlat.new()
	_box.bg_color = PANEL
	_box.set_corner_radius_all(9)
	_box.border_color = PANEL_EDGE
	_box.set_border_width_all(1)
	_box.anti_aliasing = true
	var g := get_node_or_null("/root/Gore")
	if g != null:
		g.screen_blood.connect(_on_screen_blood)

func flash_hit() -> void:
	hit_flash = 0.15
	hint_time = minf(hint_time, 5.0)

func flash_kill() -> void:
	kill_flash = 0.45

## A line in the kill feed (top right).
func feed(text: String, sub := "", col := COL) -> void:
	_feed.push_front({"text": text, "sub": sub, "t": 5.0, "col": col})
	while _feed.size() > 6:
		_feed.pop_back()

## Blood on the camera: `amount` 0..1, `at` screen position.
func _on_screen_blood(amount: float, at: Vector2) -> void:
	if recording and _splats.size() > 12:
		return
	var vp := size
	var p := at
	if p.x < 0 or p.y < 0 or p.x > vp.x or p.y > vp.y:
		# away from the crosshair: around the edges of the view
		var ang := _rng.randf() * TAU
		var e := Vector2(cos(ang), sin(ang) * 0.8) * _rng.randf_range(0.55, 0.95)
		p = vp * 0.5 + e * vp * 0.5
	# keep the middle readable: blood near the crosshair slides outwards
	var off := (p - vp * 0.5) / (vp * 0.5)
	if off.length() < 0.45:
		var dir := off.normalized() if off.length() > 0.01 else Vector2(cos(_rng.randf() * TAU), sin(_rng.randf() * TAU))
		p = vp * 0.5 + dir * _rng.randf_range(0.5, 0.85) * vp * 0.5
	_splats.append({"p": p, "r": lerpf(14.0, 46.0, amount) * _rng.randf_range(0.7, 1.3), "t": 3.5, "seed": _rng.randi()})
	while _splats.size() > 40:
		_splats.pop_front()

func _process(delta: float) -> void:
	hit_flash = maxf(0.0, hit_flash - delta)
	kill_flash = maxf(0.0, kill_flash - delta)
	hint_time = maxf(0.0, hint_time - delta)
	for f in _feed:
		f.t = float(f.t) - delta
	while not _feed.is_empty() and float(_feed.back().t) <= 0.0:
		_feed.pop_back()
	for s in _splats:
		s.t = float(s.t) - delta
	while not _splats.is_empty() and float(_splats.front().t) <= 0.0:
		_splats.pop_front()
	queue_redraw()

func _panel(r: Rect2, col := PANEL) -> void:
	_box.bg_color = col
	draw_style_box(_box, r)

func _text(font: Font, pos: Vector2, s: String, sz: int, col: Color, align := HORIZONTAL_ALIGNMENT_LEFT, width := -1.0) -> void:
	# a soft dark outline keeps text readable on bright floors
	draw_string_outline(font, pos, s, align, width, sz, 4, Color(0, 0, 0, col.a * 0.35))
	draw_string(font, pos, s, align, width, sz, col)

func _draw() -> void:
	var vp := size
	var font := ThemeDB.fallback_font
	var c := vp * 0.5

	_draw_screen_blood()

	# ---- crosshair (with a dark outline)
	var gap := 5.0 + spread * 3.2
	var ln := 8.0
	var col := Color(0.55, 0.9, 1.0, 0.95) if flying else COL
	for d in [Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1)]:
		draw_line(c + d * gap, c + d * (gap + ln), Color(0, 0, 0, 0.45), 4.0, true)
	for d in [Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1)]:
		draw_line(c + d * gap, c + d * (gap + ln), col, 2.0, true)
	draw_circle(c, 2.0, Color(0, 0, 0, 0.45))
	draw_circle(c, 1.3, col)

	# ---- hit / kill marker
	if kill_flash > 0.0:
		var k := clampf(kill_flash / 0.3, 0.0, 1.0)
		var a := 8.0 + (1.0 - k) * 4.0
		var b := 20.0 + (1.0 - k) * 6.0
		for d in [Vector2(1, 1), Vector2(-1, 1), Vector2(1, -1), Vector2(-1, -1)]:
			draw_line(c + d * a, c + d * b, Color(0, 0, 0, 0.5 * k), 5.0, true)
			draw_line(c + d * a, c + d * b, Color(RED, k), 3.0, true)
	elif hit_flash > 0.0:
		var hc := Color(1, 1, 1, clampf(hit_flash / 0.1, 0.0, 1.0))
		for d in [Vector2(1, 1), Vector2(-1, 1), Vector2(1, -1), Vector2(-1, -1)]:
			draw_line(c + d * 7.0, c + d * 15.0, hc, 2.2, true)

	# ---- title
	_panel(Rect2(16, 16, 200, 40))
	_text(font, Vector2(30, 44), "GRAYBOX", 22, COL)
	var tw := font.get_string_size("GRAYBOX", HORIZONTAL_ALIGNMENT_LEFT, -1, 22).x
	draw_string(font, Vector2(34 + tw, 44), "sandbox", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, DIM)
	draw_rect(Rect2(16, 26, 3, 20), ACC)

	# ---- population panel (top right)
	var pw := 300.0
	var px := vp.x - pw - 16.0
	_panel(Rect2(px, 16, pw, 40))
	var cells := [["ALIVE", str(alive), COL], ["DOWN", str(down), RED if down > 0 else COL], ["IN COVER", str(in_cover), Color(0.55, 0.85, 1.0, 0.95)]]
	for i in cells.size():
		var cx := px + 14.0 + i * (pw - 20.0) / 3.0
		draw_string(font, Vector2(cx, 31), cells[i][0], HORIZONTAL_ALIGNMENT_LEFT, -1, 10, DIM)
		_text(font, Vector2(cx, 50), cells[i][1], 18, cells[i][2])

	# ---- kill feed
	var fy := 72.0
	for f in _feed:
		var a := clampf(float(f.t) / 0.6, 0.0, 1.0)
		var txt: String = f.text
		var sub: String = f.sub
		var w1 := font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 14).x
		var w2 := font.get_string_size(sub, HORIZONTAL_ALIGNMENT_LEFT, -1, 11).x if sub != "" else 0.0
		var bw := w1 + w2 + (34.0 if sub != "" else 24.0)
		var bx := vp.x - 16.0 - bw
		_panel(Rect2(bx, fy, bw, 26), Color(PANEL, PANEL.a * a))
		draw_rect(Rect2(bx, fy + 5, 3, 16), Color(f.col, a))
		draw_string(font, Vector2(bx + 12, fy + 18), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(f.col, a))
		if sub != "":
			draw_string(font, Vector2(bx + 22 + w1, fy + 18), sub, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(DIM, DIM.a * a))
		fy += 31.0

	# ---- weapon card (bottom right)
	var cw := 236.0
	var ch := 86.0
	var cx0 := vp.x - cw - 16.0
	var cy0 := vp.y - ch - 16.0
	_panel(Rect2(cx0, cy0, cw, ch))
	draw_string(font, Vector2(cx0 + 16, cy0 + 24), weapon, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, DIM)
	var ammo_col := COL if ammo > 0 else RED
	if weapon == "GRENADE":
		_text(font, Vector2(cx0 + 16, cy0 + 62), "INF", 32, COL)
	else:
		var at := str(ammo)
		_text(font, Vector2(cx0 + 16, cy0 + 62), at, 34, ammo_col)
		var aw := font.get_string_size(at, HORIZONTAL_ALIGNMENT_LEFT, -1, 34).x
		draw_string(font, Vector2(cx0 + 22 + aw, cy0 + 62), "/ %d" % mag_size, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, DIM)
		# magazine pips
		var n := mini(mag_size, 30)
		var pip_w := minf(4.0, (cw - 32.0) / float(n) - 2.0)
		for i in n:
			var full := i < int(round(float(ammo) / float(mag_size) * n))
			draw_rect(Rect2(cx0 + 16 + i * (pip_w + 2.0), cy0 + ch - 14, pip_w, 5), Color(COL, 0.9) if full else Color(1, 1, 1, 0.13))
	if reloading:
		var rc := Vector2(cx0 + cw - 36, cy0 + 44)
		draw_arc(rc, 17.0, 0.0, TAU, 40, Color(1, 1, 1, 0.14), 3.0, true)
		draw_arc(rc, 17.0, -PI * 0.5, -PI * 0.5 + TAU * (1.0 - reload_frac), 40, ACC, 3.0, true)
		draw_string(font, Vector2(rc.x - 30, rc.y + 34), "RELOAD", HORIZONTAL_ALIGNMENT_CENTER, 60, 10, COL)

	# ---- weapon slots (bottom centre-left)
	var sx := 16.0
	var sy := vp.y - 16.0 - 38.0
	for i in SLOTS.size():
		var on := i == weapon_idx
		var label: String = "%d  %s" % [i + 1, SLOTS[i]]
		var w := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x + 24.0
		_panel(Rect2(sx, sy, w, 38), Color(0.12, 0.05, 0.05, 0.7) if on else PANEL)
		if on:
			draw_rect(Rect2(sx, sy + 34, w, 4), ACC)
		draw_string(font, Vector2(sx + 12, sy + 24), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, COL if on else DIM)
		sx += w + 6.0
	# status chips
	var chips := ["AI %s" % ("ON" if ai_on else "OFF"), "GORE %s" % GORE_NAMES[clampi(gore_level, 0, 2)]]
	for s in chips:
		var w := font.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1, 11).x + 20.0
		_panel(Rect2(sx + 8, sy + 8, w, 22))
		draw_string(font, Vector2(sx + 18, sy + 23), s, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, DIM)
		sx += w + 6.0

	# ---- hints
	if hint_time > 0.0 and not recording:
		var ha := clampf(hint_time / 1.5, 0.0, 1.0)
		var rows := [
			[["WASD", "move"], ["SHIFT", "sprint"], ["SPACE", "jump"], ["LMB", "fire"], ["RMB", "aim"], ["R", "reload"]],
			[["1 2 3", "weapons"], ["G", "spawn"], ["X", "clear people"], ["C", "clean blood"], ["B", "gore level"]],
			[["T", "AI on/off"], ["V", "fly"], ["ESC", "free mouse"]],
		]
		var y := vp.y - 16.0 - 38.0 - 14.0 - rows.size() * 28.0
		for row in rows:
			var x := 16.0
			for kv in row:
				var kw := font.get_string_size(kv[0], HORIZONTAL_ALIGNMENT_LEFT, -1, 11).x + 14.0
				_box.bg_color = Color(1, 1, 1, 0.12 * ha)
				draw_style_box(_box, Rect2(x, y, kw, 20))
				draw_string(font, Vector2(x + 7, y + 14), kv[0], HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(1, 1, 1, 0.9 * ha))
				x += kw + 6.0
				draw_string(font, Vector2(x, y + 14), kv[1], HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.85, 0.87, 0.9, 0.75 * ha))
				x += font.get_string_size(kv[1], HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x + 16.0
			y += 28.0

	# ---- fly mode banner
	if flying and not recording:
		var fl := "FLY  %.0f m/s" % fly_speed
		var fw := font.get_string_size(fl, HORIZONTAL_ALIGNMENT_LEFT, -1, 16).x
		_panel(Rect2(c.x - fw * 0.5 - 14, c.y + 34, fw + 28, 28))
		draw_string(font, Vector2(c.x - fw * 0.5, c.y + 54), fl, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color(0.6, 0.92, 1.0, 0.95))
		var sub := "SPACE up  CTRL down  SHIFT boost  WHEEL speed  V land"
		draw_string(font, Vector2(c.x - font.get_string_size(sub, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x * 0.5, c.y + 80), sub, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.82, 0.88, 0.92, 0.7))

## Procedural splat textures: metaball lobes + spikes + satellite drops,
## dark rim, thin translucent middle (blood on glass), and a drip.
var _tex: Array = []

func _make_splat_tex(seed_: int) -> ImageTexture:
	var n := 128
	var rr := RandomNumberGenerator.new()
	rr.seed = seed_
	var balls: Array = []
	for i in 7:
		var ang := rr.randf() * TAU
		balls.append([Vector2(64, 56) + Vector2(cos(ang), sin(ang)) * rr.randf_range(0, 15), rr.randf_range(9, 17)])
	for i in 9:
		var ang := rr.randf() * TAU
		var d := rr.randf_range(24, 52)
		balls.append([Vector2(64, 56) + Vector2(cos(ang), sin(ang)) * d, rr.randf_range(1.5, 4.5)])
	for i in 5:   # spikes as chains of small balls
		var ang := rr.randf() * TAU
		for k in 6:
			var d := 14.0 + k * 5.0
			balls.append([Vector2(64, 56) + Vector2(cos(ang), sin(ang)) * d, 4.0 - k * 0.5])
	var dx := 64.0 + rr.randf_range(-10, 10)   # a drip down
	for k in 14:
		balls.append([Vector2(dx, 64 + k * 4.2), 3.6 - k * 0.12])
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	for y in n:
		for x in n:
			var f := 0.0
			var pt := Vector2(x, y)
			for b in balls:
				var r: float = b[1]
				f += r * r / maxf((pt - b[0]).length_squared(), 0.5)
			var a := smoothstep(0.85, 1.15, f)
			if a <= 0.0:
				continue
			# rim darker and more opaque, middle thinner
			var rim := 1.0 - smoothstep(1.1, 3.0, f)
			var col := Color(lerpf(0.42, 0.22, rim), 0.0, 0.015, a * lerpf(0.62, 0.95, rim))
			img.set_pixel(x, y, col)
	return ImageTexture.create_from_image(img)

func _draw_screen_blood() -> void:
	if _splats.is_empty():
		return
	if _tex.is_empty():
		for k in 4:
			_tex.append(_make_splat_tex(1000 + k * 77))
	for s in _splats:
		var life := float(s.t)
		var a := clampf(life / 1.4, 0.0, 1.0)
		var sd := int(s.seed)
		var r := float(s.r) * 2.3
		var run := (3.5 - life) * 0.05
		var p: Vector2 = s.p
		var tex: ImageTexture = _tex[absi(sd) % _tex.size()]
		var flip := 1.0 if (sd >> 3) & 1 == 0 else -1.0
		draw_set_transform(p, 0.0, Vector2(flip, 1.0 + run))
		draw_texture_rect(tex, Rect2(-r, -r * 0.87, r * 2.0, r * 2.0), false, Color(1, 1, 1, a))
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

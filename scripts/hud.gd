extends Control
## Crosshair, hit marker, ammo, population counters and control hints.

var ammo := 30
var mag_size := 30
var reloading := false
var reload_frac := 1.0
var alive := 0
var down := 0
var spread := 0.0
var hit_flash := 0.0
var hint_time := 20.0
var flying := false
var fly_speed := 10.0
var recording := false           # clip recording: no hints / fly banner
var weapon := "RIFLE"
var ai_on := true

const COL := Color(0.93, 0.95, 0.97, 0.92)
const DIM := Color(0.78, 0.81, 0.85, 0.62)
const RED := Color(0.96, 0.2, 0.17, 0.96)

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

func flash_hit() -> void:
	hit_flash = 0.15
	hint_time = minf(hint_time, 5.0)

func _process(delta: float) -> void:
	hit_flash = maxf(0.0, hit_flash - delta)
	hint_time = maxf(0.0, hint_time - delta)
	queue_redraw()

func _draw() -> void:
	var vp := size
	var font := ThemeDB.fallback_font
	var c := vp * 0.5

	# crosshair
	var gap := 5.0 + spread * 3.2
	var ln := 8.0
	var col := Color(0.55, 0.9, 1.0, 0.95) if flying else COL
	for d in [Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1)]:
		draw_line(c + d * gap, c + d * (gap + ln), col, 2.0, true)
	draw_circle(c, 1.3, col)

	# hit marker
	if hit_flash > 0.0:
		var hc := Color(1, 1, 1, clampf(hit_flash / 0.1, 0.0, 1.0))
		var a := 7.0
		var b := 15.0
		for d in [Vector2(1, 1), Vector2(-1, 1), Vector2(1, -1), Vector2(-1, -1)]:
			draw_line(c + d * a, c + d * b, hc, 2.2, true)

	# title
	draw_string(font, Vector2(24, 40), "GRAYBOX", HORIZONTAL_ALIGNMENT_LEFT, -1, 26, COL)
	draw_string(font, Vector2(25 + font.get_string_size("GRAYBOX", HORIZONTAL_ALIGNMENT_LEFT, -1, 26).x, 40), "// sandbox", HORIZONTAL_ALIGNMENT_LEFT, -1, 14, DIM)

	# population
	var pop := "PEOPLE  %d      DOWN  %d" % [alive, down]
	draw_string(font, Vector2(vp.x - 400, 40), pop, HORIZONTAL_ALIGNMENT_RIGHT, 376, 17, COL)

	# hints
	if hint_time > 0.0 and not recording:
		var ha := clampf(hint_time / 1.5, 0.0, 1.0)
		var lines := [
			"WASD move   SHIFT sprint   SPACE jump",
			"LMB fire   RMB aim   R reload   1 rifle  2 shotgun  3 grenade",
			"G spawn a person   X clear everyone   T people wander %s   V fly mode   ESC free mouse" % ("on" if ai_on else "off"),
		]
		for i in lines.size():
			draw_string(font, Vector2(24, vp.y - 82 + i * 22), lines[i], HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(0.85, 0.87, 0.9, 0.7 * ha))

	# fly mode banner
	if flying and not recording:
		var fl := "FLY  %.0f m/s" % fly_speed
		var fw := font.get_string_size(fl, HORIZONTAL_ALIGNMENT_LEFT, -1, 16).x
		draw_rect(Rect2(c.x - fw * 0.5 - 14, c.y + 34, fw + 28, 28), Color(0.03, 0.05, 0.07, 0.62))
		draw_string(font, Vector2(c.x - fw * 0.5, c.y + 54), fl, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color(0.6, 0.92, 1.0, 0.95))
		var sub := "SPACE up  CTRL down  SHIFT boost  WHEEL speed  V land"
		draw_string(font, Vector2(c.x - font.get_string_size(sub, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x * 0.5, c.y + 80), sub, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.82, 0.88, 0.92, 0.7))

	# ammo
	var ammo_col := COL if ammo > 0 else RED
	var at := "%d / %d" % [ammo, mag_size] if weapon != "GRENADE" else "INF"
	draw_string(font, Vector2(vp.x - 220, vp.y - 30), at, HORIZONTAL_ALIGNMENT_RIGHT, 196, 30, ammo_col)
	draw_string(font, Vector2(vp.x - 220, vp.y - 58), weapon, HORIZONTAL_ALIGNMENT_RIGHT, 196, 12, DIM)
	if reloading:
		var w := 120.0
		var rx := vp.x - 144.0 - w * 0.5 - 40.0
		draw_rect(Rect2(rx, vp.y - 116, w, 4), Color(1, 1, 1, 0.18))
		draw_rect(Rect2(rx, vp.y - 116, w * (1.0 - reload_frac), 4), COL)
		draw_string(font, Vector2(rx, vp.y - 124), "RELOADING", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, COL)

extends Node2D
class_name GameHUD

# HUD drawing, hosted on a CanvasLayer so it renders above the playfield
# and stays still during screen shake. Reads run state from GameManager and
# feedback state (popups/banner/clock) from the owning GameplayController.

var ctrl  # GameplayController

const TOAST_LIFE = 3.0
var toasts: Array = []  # {name, age}

# Queue an achievement-unlocked banner (non-blocking — never pauses the tree).
func achievement_toast(name: String):
	toast("★  ACHIEVEMENT — %s" % name)

func toast(text: String):
	toasts.append({"name": text, "age": 0.0})

func _process(delta):
	if toasts.is_empty():
		return
	for to in toasts:
		to.age += delta
	toasts = toasts.filter(func(to): return to.age < TOAST_LIFE)
	queue_redraw()

# Text that stays readable over any backdrop: a dark rim instead of a shadow.
func _rimmed(font: Font, pos: Vector2, text: String, size: int, col: Color, rim: int = 8):
	draw_string_outline(font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, rim, Color(0.13, 0.07, 0.03, col.a * 0.9))
	draw_string(font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, col)

static func panel_style(bg := Color(0.18, 0.12, 0.07, 0.85)) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.set_corner_radius_all(10)
	sb.border_color = Color(0.85, 0.68, 0.3, 0.6)
	sb.set_border_width_all(2)
	return sb

func _draw():
	if ctrl == null:
		return
	var font = ThemeDB.fallback_font
	var s = GameManager.current_state

	# ── fever wash, pulsing edge vignette + banner ──
	if s.fever_active:
		var pulse = 0.5 + 0.5 * sin(Time.get_ticks_msec() / 1000.0 * 6.0)
		draw_rect(Rect2(0, 0, 1280, 720), Color(1.0, 0.2, 1.0, 0.04 + 0.03 * pulse))
		var edge = Color(1.0, 0.25, 0.9, 0.12 + 0.14 * pulse)
		var thick = 16.0 + 10.0 * pulse
		draw_rect(Rect2(0, 0, 1280, thick), edge)
		draw_rect(Rect2(0, 720 - thick, 1280, thick), edge)
		draw_rect(Rect2(0, 0, thick, 720), edge)
		draw_rect(Rect2(1280 - thick, 0, thick, 720), edge)
	# ── lives panel (hearts) ──
	panel_style().draw(get_canvas_item(), Rect2(10, 8, 150, 52))
	for i in range(3):
		var cx = 40.0 + i * 42.0
		var col = Color.CRIMSON if i < s.lives else Color(0.35, 0.3, 0.28)
		draw_circle(Vector2(cx - 6, 28), 8.0, col)
		draw_circle(Vector2(cx + 6, 28), 8.0, col)
		draw_colored_polygon(PackedVector2Array([
			Vector2(cx - 13, 31), Vector2(cx + 13, 31), Vector2(cx, 48)
		]), col)

	# mode · stage and the equipped knife, under the hearts; the ink flips to
	# cream once the venue darkens
	var dark_wall: bool = ctrl.kitchen.tier >= 4
	draw_string(font, Vector2(14, 84), "%s · %s %d" % [s.mode.capitalize(), "Wave" if s.mode == "endless" else "Stage", s.stage], HORIZONTAL_ALIGNMENT_LEFT, -1, 17, Color(1.0, 0.94, 0.82) if dark_wall else Color(0.35, 0.22, 0.1))
	var knife = SaveDataManager.equipped_knife()
	if not knife.is_empty():
		draw_string(font, Vector2(14, 106), "%s ×%.1f" % [knife.get("name", ""), knife.get("damage", 1.0)], HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(0.93, 0.85, 0.72) if dark_wall else Color(0.45, 0.3, 0.15))

	# ── score panel, top right ──
	panel_style().draw(get_canvas_item(), Rect2(1040, 8, 230, 66))
	var score_text = "%d" % s.score
	var ss = font.get_string_size(score_text, HORIZONTAL_ALIGNMENT_CENTER, -1, 28)
	draw_string(font, Vector2(1256 - ss.x, 40), score_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 28, Color.WHITE)
	draw_string(font, Vector2(1052, 38), "SCORE", HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(0.85, 0.68, 0.3))
	var coin_text = "%d coins" % s.coins_earned
	var cs = font.get_string_size(coin_text, HORIZONTAL_ALIGNMENT_CENTER, -1, 16)
	draw_string(font, Vector2(1256 - cs.x, 64), coin_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color.GOLD)

	_draw_run_panel(font, s)

	# ── rising quality popups above the potato ──
	for p in ctrl.popups:
		var frac: float = p.age / ctrl.POPUP_LIFE
		var col: Color = p.color
		col.a = minf(1.0, (1.0 - frac) * 2.0)
		# snap in slightly oversized, then settle
		var size := int(32.0 + 14.0 * maxf(0.0, 1.0 - p.age / 0.12))
		var ps = font.get_string_size(p.text, HORIZONTAL_ALIGNMENT_CENTER, -1, size)
		var py: float = 212.0 - frac * 34.0 - p.slot * 54.0
		_rimmed(font, Vector2(640 - ps.x / 2, py), p.text, size, col)
		if p.note != "":
			var ns = font.get_string_size(p.note, HORIZONTAL_ALIGNMENT_CENTER, -1, 16)
			_rimmed(font, Vector2(640 - ns.x / 2, py + 21), p.note, 16, Color(1.0, 0.95, 0.85, col.a), 6)

	# ── stage banner ──
	if ctrl.banner_age < 1.5:
		var alpha = 1.0 if ctrl.banner_age < 1.0 else (1.5 - ctrl.banner_age) * 2.0
		var bs = font.get_string_size(ctrl.banner_text, HORIZONTAL_ALIGNMENT_CENTER, -1, 56)
		draw_rect(Rect2(0, 300, 1280, 110), Color(0.1, 0.06, 0.03, 0.82 * alpha))
		draw_rect(Rect2(0, 300, 1280, 4), Color(0.85, 0.68, 0.3, alpha))
		draw_rect(Rect2(0, 406, 1280, 4), Color(0.85, 0.68, 0.3, alpha))
		draw_string(font, Vector2(643 - bs.x / 2, 375), ctrl.banner_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 56, Color(0, 0, 0, 0.5 * alpha))
		draw_string(font, Vector2(640 - bs.x / 2, 372), ctrl.banner_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 56, Color(1.0, 0.85, 0.3, alpha))

	# ── opponent panel (LAN multiplayer only) ──
	if MultiplayerManager.is_in_multiplayer:
		panel_style(Color(0.12, 0.08, 0.18, 0.88)).draw(get_canvas_item(), Rect2(10, 124, 200, 68))
		var tag := "OPPONENT"
		if MultiplayerManager.opponent_left:
			tag = "LEFT"
		elif MultiplayerManager.opponent_done:
			tag = "FINISHED"
		draw_string(font, Vector2(22, 146), tag, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(0.75, 0.58, 0.9))
		var opp_txt := "%d pts" % MultiplayerManager.opponent_score
		draw_string(font, Vector2(22, 174), opp_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 22, Color.WHITE)
		for i in range(3):
			var hx := 128.0 + i * 22.0
			var hcol := Color.CRIMSON if i < MultiplayerManager.opponent_lives else Color(0.35, 0.3, 0.28)
			draw_circle(Vector2(hx - 4, 148), 5.0, hcol)
			draw_circle(Vector2(hx + 4, 148), 5.0, hcol)
			draw_colored_polygon(PackedVector2Array([
				Vector2(hx - 8, 151), Vector2(hx + 8, 151), Vector2(hx, 163)
			]), hcol)

	# ── toasts (bottom right, clear of the potato, the track and the boss bar) ──
	for i in range(toasts.size()):
		var to = toasts[i]
		var frac: float = to.age / TOAST_LIFE
		var a := clampf(minf(frac / 0.08, (1.0 - frac) / 0.2), 0.0, 1.0)
		var tsz := font.get_string_size(to.name, HORIZONTAL_ALIGNMENT_CENTER, -1, 18)
		var chip := Rect2(1264 - tsz.x - 32 + (1.0 - a) * 30.0, 668 - i * 44.0, tsz.x + 32, 36)
		var box := panel_style(Color(0.2, 0.14, 0.06, 0.94 * a))
		box.border_color.a *= a
		box.draw(get_canvas_item(), chip)
		draw_string(font, chip.position + Vector2(16, 24), to.name, HORIZONTAL_ALIGNMENT_LEFT, -1, 18, Color(1.0, 0.85, 0.35, a))

	# ── ESC hint ──
	draw_string(font, Vector2(20, 706), "[ESC] Pause      [SPACE] / click: cut      [X] / right-click: bin", HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(0.9, 0.85, 0.75, 0.5))

# ── the run panel, top centre: the stage's potatoes as pips, the combo, and
# the FEVER meter (which doubles as FEVER's countdown) ──
const PIP_COLORS = {"PERFECT": Color(1.0, 0.84, 0.25), "GREAT": Color(0.55, 0.9, 0.45), "GOOD": Color(0.92, 0.9, 0.84)}
var _fever_full: float = 1.0

func _draw_run_panel(font: Font, s):
	var box := Rect2(430, 8, 420, 78)
	var sb := panel_style()
	if s.fever_active:
		sb.bg_color = Color(0.32, 0.06, 0.3, 0.92)
		sb.border_color = Color(1.0, 0.5, 0.95)
	sb.draw(get_canvas_item(), box)

	var total: int = ctrl.stage_potatoes.size()
	var boss: bool = ctrl.current_minigame is BossMinigame
	if boss:
		var bt := "BOSS FIGHT"
		var bs := font.get_string_size(bt, HORIZONTAL_ALIGNMENT_CENTER, -1, 14)
		draw_string(font, Vector2(640 - bs.x / 2, 28), bt, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(1.0, 0.6, 0.45))
	elif total > 0:
		var gap := minf(21.0, 388.0 / total)
		for i in total:
			var c := Vector2(640 + (i - (total - 1) * 0.5) * gap, 23)
			var r := minf(6.0, gap * 0.36)
			if i < ctrl.stage_results.size():
				var q: String = ctrl.stage_results[i]
				if q in PIP_COLORS:
					draw_circle(c, r, PIP_COLORS[q])
				else:
					for d in [Vector2(r, r), Vector2(r, -r)]:
						draw_line(c - d * 0.8, c + d * 0.8, Color(1.0, 0.35, 0.25), 3.0, true)
			elif i == ctrl.current_potato_index - 1:
				draw_circle(c, r + 1.0 + 2.0 * MinigameBase.beat_pulse(), Color(1.0, 0.95, 0.8))
			else:
				draw_arc(c, r - 0.5, 0, TAU, 14, Color(0.8, 0.68, 0.5, 0.6), 1.6, true)

	var line: String = "COMBO  x%d" % s.combo if s.combo > 1 else "Build a combo"
	var lsize: int = 20 + mini(s.combo, 20) / 3 if s.combo > 1 else 16
	var ls := font.get_string_size(line, HORIZONTAL_ALIGNMENT_CENTER, -1, lsize)
	draw_string(font, Vector2(640 - ls.x / 2, 58), line, HORIZONTAL_ALIGNMENT_LEFT, -1, lsize,
			Color(1.0, 0.82, 0.3) if s.combo > 1 else Color(0.75, 0.66, 0.52))

	# FEVER meter
	var bar := Rect2(500, 68, 334, 10)
	draw_string(font, Vector2(444, 78), "FEVER", HORIZONTAL_ALIGNMENT_LEFT, -1, 13,
			Color(1.0, 0.6, 0.95) if s.fever_active else Color(0.85, 0.68, 0.3))
	draw_rect(bar, Color(0.07, 0.04, 0.05))
	var fill: float = float(s.fever_charge) / GameManager.FEVER_FULL
	if s.fever_active:
		_fever_full = maxf(_fever_full, s.fever_left)
		fill = s.fever_left / _fever_full
	else:
		_fever_full = 1.0
	var glow := 0.25 * MinigameBase.beat_pulse() if s.fever_active or fill > 0.75 else 0.0
	draw_rect(Rect2(bar.position, Vector2(bar.size.x * clampf(fill, 0.0, 1.0), bar.size.y)),
			Color(1.0, 0.35, 0.88).lightened(glow) if s.fever_active else Color(0.86, 0.36, 0.74).lightened(glow))
	draw_rect(bar, Color(0.85, 0.68, 0.3, 0.5), false, 1.5)

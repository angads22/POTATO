extends MinigameBase
class_name BossMinigame

# The Colossal Spud — the championship finale. Unlike the one-cut minigames
# this one stays active across many swings: a beat-locked sweep (so a human
# and the headless auto-player, which seeks `cursor` to 0.5, both drive it),
# an HP bar, and a giant cracked potato whose skin splits open as its health
# drains. The cursor crosses the centre on beats 1 and 3 of every bar — the
# kick and the snare of the boss theme. It reports a single completion when
# the boss falls; mid-fight misses cost lives through GameManager (a death
# ends the run via the normal path).

const PERFECT_W = 0.03
const GREAT_W = 0.07
const GOOD_W = 0.13
const MAX_HP = 8
const BOSS_POS = Vector2(640, 330)
const BOSS_W = 170.0
const BOSS_H = 118.0
const IDLE_PASSES = 4    # let this many strike beats go by and it hits back
const SWEEP_BEATS = 2.0

var ctrl  # GameplayController — shared feedback (knife chop, popups, shake, Fx)
var cursor: float = 0.0
var max_hp: int = MAX_HP    # Endless bosses get tougher (set before start)
var boss_hp: int = MAX_HP
var hit_flash: float = 0.0
var defeated: bool = false
var _swung_on := -999   # one strike per centre pass
var _last_pass := -1    # last pass you swung on (or were punished on)
var lunge: float = 0.0  # 1 → 0 as it lashes out
var _skin := PackedVector2Array()

func start_minigame(potato: Dictionary, origin_beat: float = -1.0e9):
	super.start_minigame(potato, origin_beat)
	# phase 0.5 puts the centre crossings on even beats (1 and 3 of the bar);
	# the cursor starts at the left end one beat before the fight begins
	set_sweep(SWEEP_BEATS, 0.5)
	cursor = 0.0
	boss_hp = max_hp
	defeated = false
	_swung_on = -999
	_last_pass = -1
	_skin = PotatoVisual.blob(BOSS_W, BOSS_H, [0.05, 0.04, 0.025], [0.9, 2.2, 4.0])

func sweep_phase() -> float:
	# unlike the one-cut sweeps this one also runs during the count-in beat
	return _sweep_ref_phase + beats() / _sweep_beats

func _process(delta):
	if not is_active or defeated or not GameManager.current_state.is_running:
		return
	cursor = sweep_cursor() if beats() >= -1.0 else 0.0
	hit_flash = maxf(0.0, hit_flash - delta * 3.0)
	lunge = maxf(0.0, lunge - delta * 2.5)
	# standing still is not a strategy: a pass is spent once its window closes
	var spent := floori((beats() - 0.5) / 2.0)
	if spent - _last_pass >= IDLE_PASSES:
		_last_pass = spent
		lunge = 1.0
		_hurt_player("TOO SLOW!  -1 LIFE")
	queue_redraw()

func _on_primary_input():
	if defeated or not is_active or not GameManager.current_state.is_running:
		return
	cursor = sweep_cursor()
	# one landed strike per centre pass, so mashing can't farm hits (a wild
	# swing still costs a life, which is its own deterrent)
	var pass_id := roundi(beats() / 2.0)
	var quick := pass_id - _last_pass <= 1   # no strike beat skipped
	var q = judge(abs(cursor - 0.5), PERFECT_W, GREAT_W, GOOD_W)
	if q != "MISS":
		if pass_id == _swung_on:
			return
		_swung_on = pass_id
	_last_pass = maxi(_last_pass, pass_id)
	if q == "MISS":
		_hurt_player("MISS", sweep_offset())
		return  # a death flips is_running off; _process/_input then stand down
	var dmg = 2 if q == "PERFECT" else 1
	boss_hp = maxi(0, boss_hp - dmg)
	hit_flash = 1.0
	var pts = GameManager.add_score(int(potato_data.get("base_points", 200)), q, quick)
	GameManager.add_combo()
	GameManager.record_cut(q)
	if ctrl:
		ctrl.knife.chop()
		ctrl._popup("%s  +%d" % [q, pts], ctrl._quality_color(q), ctrl.timing_note(q, sweep_offset(), quick))
		ctrl.feed_fever(q)
		ctrl.sync_opponent()
		ctrl.add_shake(8.0)
		if SaveDataManager.settings.get("particle_effects", true):
			Fx.burst(ctrl, BOSS_POS, Color(0.72, 0.52, 0.26))
	AudioManager.play_sfx("boss_hit")
	if q == "PERFECT":
		AudioManager.play_sfx("cut_great", -4.0)
	if boss_hp <= 0:
		defeated = true
		if ctrl:
			ctrl.add_shake(22.0)
		AudioManager.play_sfx("boss_down")
		cut_result.quality = "PERFECT"
		cut_result.score_multiplier = 1.5
		end_minigame()

func _hurt_player(text: String, off: float = NAN):
	GameManager.reset_combo()
	GameManager.record_cut("MISS")
	if ctrl:
		ctrl.stage_misses += 1
		ctrl._popup(text, Color.ORANGE_RED, ctrl.timing_note("MISS", off, false))
		ctrl.add_shake(12.0)
		ctrl.feed_fever("MISS")
	AudioManager.play_sfx("cut_miss")
	GameManager.lose_life()   # last: this can end the run
	if ctrl:
		ctrl.sync_opponent()

func _draw():
	if not shown():
		return
	var hp_frac := float(boss_hp) / float(max_hp)

	# ── the Colossal Spud, splitting open as its HP drops ──
	var pulse := beat_pulse(4.0)
	var anger := clampf((beats() / 2.0 - _last_pass - 1.0) / (IDLE_PASSES - 1.0), 0.0, 1.0) if is_active else 0.0
	var c := BOSS_POS + Vector2(randf_range(-1, 1), randf_range(-1, 1)) * (hit_flash * 6.0 + anger * 2.0)
	var grow := 1.0 + 0.03 * pulse + 0.22 * sin(lunge * PI)
	var skin := Color(0.74, 0.54, 0.3).lerp(Color(0.6, 0.4, 0.22), 1.0 - hp_frac)
	skin = skin.lerp(Color(0.85, 0.25, 0.12), anger * 0.45).lerp(Color.WHITE, hit_flash * 0.45)
	draw_set_transform(Vector2(c.x, BOSS_POS.y + BOSS_H + 4), 0.0, Vector2(1.0, 0.16))
	draw_circle(Vector2.ZERO, BOSS_W, Color(0, 0, 0, 0.3))
	draw_set_transform(c, 0.0, Vector2(grow, grow * (1.0 - 0.04 * pulse)))
	PotatoVisual.paint_blob(self, _skin, skin, 5.0)
	var ink := Color(0.16, 0.09, 0.05)
	# wounds: one more strip of flesh shows for every quarter of its health
	for i in range(ceili((1.0 - hp_frac) * 5.0)):
		var wx: float = [-104.0, 98.0, -20.0, 128.0, -138.0][i]
		var top := -BOSS_H * 0.72 if i < 3 else -BOSS_H * 0.3
		var wl := 54.0 if i < 3 else 40.0
		draw_colored_polygon(PackedVector2Array([Vector2(wx, top), Vector2(wx + 9, top + wl * 0.5),
			Vector2(wx + 3, top + wl), Vector2(wx - 7, top + wl * 0.5)]), Color(0.98, 0.9, 0.66))
		draw_polyline(PackedVector2Array([Vector2(wx, top), Vector2(wx + 9, top + wl * 0.5),
			Vector2(wx + 3, top + wl), Vector2(wx - 7, top + wl * 0.5), Vector2(wx, top)]), ink, 2.5, true)
	# face: eyes track the cursor, brows drop as it gets hurt or impatient
	var fury := maxf(1.0 - hp_frac, anger)
	var look := (cursor - 0.5) * 12.0
	for side in [-1.0, 1.0]:
		var eye := Vector2(side * 52.0, -14.0)
		draw_circle(eye, 21.0, ink)
		draw_circle(eye, 17.5, Color(1.0, 0.97, 0.88).lerp(Color(1.0, 0.72, 0.6), fury))
		draw_circle(eye + Vector2(look, 3), 8.0, ink)
		draw_circle(eye + Vector2(look - 3, 0), 2.5, Color.WHITE)
		draw_line(eye + Vector2(side * 28, -34 + fury * 4), eye + Vector2(-side * 20, -20 + fury * 10), ink, 9.0, true)
	var gape := 10.0 + 12.0 * fury + 6.0 * pulse
	var mouth := Rect2(-44, 34, 88, gape)
	draw_rect(mouth.grow(3), ink)
	draw_rect(mouth, Color(0.42, 0.08, 0.08))
	for i in 5:
		var tx := mouth.position.x + 4 + i * 17.0
		draw_colored_polygon(PackedVector2Array([Vector2(tx, 34), Vector2(tx + 13, 34), Vector2(tx + 6.5, 34 + gape * 0.6)]),
				Color(0.98, 0.94, 0.82))
	# a crown it did not earn
	var cy := -BOSS_H - 2.0
	var crown := PackedVector2Array([Vector2(-46, cy + 16), Vector2(-54, cy - 22), Vector2(-26, cy - 4), Vector2(0, cy - 32),
		Vector2(26, cy - 4), Vector2(54, cy - 22), Vector2(46, cy + 16)])
	draw_colored_polygon(crown, Color(1.0, 0.8, 0.25))
	crown.append(crown[0])
	draw_polyline(crown, Color(0.5, 0.3, 0.05), 3.0, true)
	for p in [Vector2(-54, cy - 22), Vector2(0, cy - 32), Vector2(54, cy - 22)]:
		draw_circle(p, 5.5, Color(0.85, 0.2, 0.25))
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

	# ── HP bar (below the combo counter so they don't collide) ──
	var bw := 600.0
	var bx := 640.0 - bw * 0.5
	var by := 118.0
	var font := ThemeDB.fallback_font
	draw_string(font, Vector2(bx, by - 8), "COLOSSAL SPUD", HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color(1.0, 0.85, 0.4))
	draw_rect(Rect2(bx - 3, by - 3, bw + 6, 26), Color(0.1, 0.07, 0.04))
	draw_rect(Rect2(bx, by, bw, 20), Color(0.25, 0.05, 0.05))
	var hp_col := Color(0.85, 0.2, 0.2).lerp(Color(0.95, 0.7, 0.2), hp_frac)
	draw_rect(Rect2(bx, by, bw * hp_frac, 20), hp_col)

	for i in range(1, max_hp):
		draw_line(Vector2(bx + bw * i / max_hp, by), Vector2(bx + bw * i / max_hp, by + 20), Color(0.1, 0.07, 0.04, 0.5), 2.0)

	# shared timing track + hint (strikes land on beats 1 and 3)
	draw_timing_track(cursor, PERFECT_W, GREAT_W, GOOD_W, false, [0, 2])
	draw_hint("[SPACE] Strike on beats 1 and 3 — the kick and the snare!")

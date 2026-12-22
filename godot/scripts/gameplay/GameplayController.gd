extends Node2D
class_name GameplayController

# Main gameplay orchestrator: builds each stage's potato sequence from the
# data tables, runs the matching minigame, and draws the HUD, quality
# popups, stage banners, fever overlay and screen shake on top.
#
# The kitchen runs on the music. Each stage has its own procedurally
# composed song (AudioManager / SongComposer) whose tempo climbs with the
# stage; potatoes land on bar lines, the cut cursor crosses the centre on
# beat 3 (the snare), FEVER fades in an extra layer of the song, and the
# boss strikes on the kick and snare. The beat clock keeps running with the
# sound off, so the game plays the same either way.

const POTATO_POS = Vector2(640, 330)
const POPUP_LIFE = 1.2
const BASE_BPM = 132.0
const FALL_SEC = 0.3          # PotatoVisual's drop-in before it lands
const MIN_GAP_BEATS = 0.75    # breathing room after a cut before the next landing
const INTRO_BEATS = 4.0       # a bar of music before a stage's first potato
const FEVER_BEATS = 16.0      # FEVER lasts four bars...
const FEVER_PERFECT_BEATS = 2.0   # ...and every PERFECT holds it open longer
const BOSS_EVERY = 5          # Endless: a Colossal Spud after every fifth wave

# one musical style per championship venue (Endless cycles through them)
const STAGE_STYLES = ["lofi", "jazz", "funky", "disco", "gameshow", "epic"]
const FarmEcon = preload("res://scripts/farm/FarmEconomy.gd")

var current_minigame: MinigameBase
var stage_potatoes: Array[Dictionary] = []
var current_potato_index: int = 0
var potato_visual: PotatoVisual
var knife: KnifeVisual
var kitchen: KitchenBackground
var hud: GameHUD
var rng := RandomNumberGenerator.new()
var stage_results: Array[String] = []   # quality per judged potato (HUD pips)
var stage_misses: int = 0      # for the "Surgical" (clean-stage) achievement

# beat scheduling: the next thing that happens, on which beat of the song
var pending_action: String = ""   # "", "spawn", "stage_clear"
var pending_beat: float = 0.0
var pause_overlay: PauseOverlay

# feedback state
var popups: Array = []           # {text, note, color, age, slot}
var banner_text: String = ""
var banner_age: float = 99.0
var shake: float = 0.0

func _ready():
	GameManager.game_ended.connect(_on_game_ended)
	GameManager.fever_deactivated.connect(_on_fever_end)

	# kitchen backdrop behind everything (z_index = -1); its grandeur climbs
	# with the stage, so the venue visibly escalates toward the world final
	kitchen = KitchenBackground.new()
	kitchen.tier = _kitchen_tier()
	kitchen.beat_sync = true
	kitchen.rail_x = 1040.0     # clear of the score panel and the HUD centre
	kitchen.rail_y = 104.0
	kitchen.rail_w = 220.0
	add_child(kitchen)

	# Multiplayer: host chose a seed and pushed it to the client, so both
	# sides generate the same potato sequence independently.
	if MultiplayerManager.is_in_multiplayer:
		rng.seed = MultiplayerManager.session_seed
	else:
		rng.randomize()

	potato_visual = PotatoVisual.new()
	potato_visual.position = POTATO_POS
	potato_visual.beat_sync = true
	add_child(potato_visual)

	knife = KnifeVisual.new()
	knife.position = POTATO_POS
	knife.beat_sync = true
	add_child(knife)

	MultiplayerManager.peer_left.connect(_on_opponent_left)

	# HUD on its own CanvasLayer: above everything, immune to screen shake
	var hud_layer := CanvasLayer.new()
	hud_layer.layer = 10
	hud = GameHUD.new()
	hud.ctrl = self
	hud_layer.add_child(hud)
	add_child(hud_layer)

	_start_stage_music()
	_show_banner(_intro_banner())
	_load_stage_potatoes()
	if _needs_coaching():
		_show_coach_card()
	else:
		_schedule("spawn", INTRO_BEATS)

func _exit_tree():
	if get_tree():
		get_tree().paused = false
	AudioManager.resume_music()

func _input(event: InputEvent):
	# ESC opens the pause menu (the run is only abandoned from there)
	if event.is_action_pressed("ui_cancel") and pause_overlay == null:
		_open_pause()
		get_viewport().set_input_as_handled()

func _notification(what):
	# a rhythm game shouldn't keep playing while you're in another window
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT and pause_overlay == null \
			and GameManager.current_state.is_running and not MultiplayerManager.is_in_multiplayer \
			and DisplayServer.get_name() != "headless":
		_open_pause()

func _process(delta):
	# screen shake decay — shaking this node moves the whole playfield
	if shake > 0.0:
		shake = maxf(0.0, shake - 40.0 * delta)
		position = Vector2(randf_range(-shake, shake), randf_range(-shake, shake))
	else:
		position = Vector2.ZERO

	_run_schedule()
	if current_minigame is PeelMinigame and current_minigame.started:
		potato_visual.peel = clampf(current_minigame.fill / current_minigame.band_centre, 0.0, 1.0)

	banner_age += delta
	for p in popups:
		p.age += delta
	popups = popups.filter(func(p): return p.age < POPUP_LIFE)

	hud.queue_redraw()

func add_shake(amount: float):
	if SaveDataManager.settings.get("screen_shake", true):
		shake = maxf(shake, amount)

# ────────────────────────────────────────────────────────
#  Music + beat scheduling
# ────────────────────────────────────────────────────────

func stage_bpm(stage: int = -1) -> float:
	if stage < 0:
		stage = GameManager.current_state.stage
	return snappedf(BASE_BPM * minf(1.5, 1.0 + (stage - 1) * 0.08), 0.5)

func stage_song(stage: int = -1) -> Dictionary:
	if stage < 0:
		stage = GameManager.current_state.stage
	return {"style": STAGE_STYLES[(stage - 1) % STAGE_STYLES.size()], "bpm": stage_bpm(stage), "seed": 100 + stage}

func boss_song() -> Dictionary:
	return {"style": "boss", "bpm": stage_bpm(), "seed": 666}

func _start_stage_music():
	var s = GameManager.current_state
	AudioManager.play_song(stage_song(), 0.6)
	if s.fever_active:
		AudioManager.set_layer("fever", true, 0.1)
	# get what comes next rendering in the background
	AudioManager.prefetch(stage_song(s.stage + 1))
	if s.mode == "championship" and s.stage >= 5:
		AudioManager.prefetch(boss_song())

func _fall_beats() -> float:
	return FALL_SEC / AudioManager.beat_sec()

# Queue the next potato/stage-clear on the first bar line at least
# `min_gap` beats from now.
func _schedule(action: String, min_gap: float = MIN_GAP_BEATS):
	pending_action = action
	pending_beat = AudioManager.next_bar(AudioManager.music_beat() + min_gap)

func _run_schedule():
	if pending_action == "" or not GameManager.current_state.is_running:
		return
	var now := AudioManager.music_beat()
	match pending_action:
		"spawn":
			# start the drop-in early so the potato lands right on the bar line
			if now >= pending_beat - _fall_beats():
				pending_action = ""
				_spawn_next_potato(pending_beat)
		"stage_clear":
			if now >= pending_beat:
				pending_action = ""
				_complete_stage()

# ────────────────────────────────────────────────────────
#  Stage construction and potato flow
# ────────────────────────────────────────────────────────

func _load_stage_potatoes():
	# Sequence comes from the data tables; length scales with the stage.
	# Every 4th slot is a rotten hazard, and any normal slot can roll golden.
	stage_potatoes.clear()
	var pool = GameData.standard_potatoes()
	var rotten = GameData.potato_by_id("rotten")
	var golden = GameData.potato_by_id("golden")
	var count = 6 + GameManager.current_state.stage * 2

	# Endless sweetens the pot: golden odds climb with every wave survived.
	# The farm's Prize Strains raise the base odds in every mode (+0.004 per
	# Strain tier, capped at +0.10: FarmEconomy.kitchen_golden_bonus).
	# Not in a duel: both sides must roll the same potatoes from the shared seed.
	var golden_chance: float = golden.get("chance", 0.07)
	if not MultiplayerManager.is_in_multiplayer:
		golden_chance += FarmEcon.kitchen_golden_bonus(SaveDataManager.farm)
	if GameManager.current_state.mode == "endless":
		golden_chance += 0.01 * GameManager.current_state.stage
	golden_chance = minf(0.35, golden_chance)

	for i in range(count):
		if i > 0 and i % 4 == 0 and not rotten.is_empty():
			stage_potatoes.append(rotten.duplicate())
		elif not golden.is_empty() and rng.randf() < golden_chance:
			stage_potatoes.append(golden.duplicate())
		else:
			stage_potatoes.append(pool[rng.randi() % pool.size()].duplicate())
	current_potato_index = 0
	stage_misses = 0
	stage_results.clear()

func _spawn_next_potato(land_beat: float = -1.0e9):
	if not GameManager.current_state.is_running:
		return
	if current_potato_index >= stage_potatoes.size():
		_complete_stage()
		return

	var potato = stage_potatoes[current_potato_index]
	current_potato_index += 1
	potato_visual.visible = true
	potato_visual.setup(potato)
	AudioManager.play_sfx("potato_drop", -4.0)
	if potato.get("rare", false):
		AudioManager.play_sfx("golden", -3.0)
	_create_minigame(potato, land_beat)

func _create_minigame(potato: Dictionary, land_beat: float = -1.0e9):
	if current_minigame:
		current_minigame.queue_free()

	match potato.get("mechanic", "slice"):
		"peel":
			current_minigame = PeelMinigame.new()
		"speed_cut":
			current_minigame = SpeedCutMinigame.new()
		"julienne":
			current_minigame = JulienneMinigame.new()
		"dodge":
			current_minigame = DodgeMinigame.new()
		_:
			current_minigame = SliceMinigame.new()

	add_child(current_minigame)
	current_minigame.minigame_completed.connect(_on_minigame_completed)
	current_minigame.start_minigame(potato, land_beat)

func _on_minigame_completed(result: Dictionary):
	var quality: String = result["quality"]
	var potato = stage_potatoes[current_potato_index - 1]
	var note := timing_note(quality, result.get("offset_beats", NAN), result.get("quick", false))
	stage_results.append(quality)

	var fx_on: bool = SaveDataManager.settings.get("particle_effects", true)

	if potato.get("rotten", false):
		if quality == "PERFECT":
			potato_visual.bin()
			GameManager.add_combo()
			GameManager.record_cut("PERFECT")
			_popup("BINNED!", Color.LIGHT_GREEN)
			AudioManager.play_sfx("bin")
		else:
			if quality == "FAIL":   # you cut it (letting it sit is a MISS)
				knife.chop()
				potato_visual.split()
			if fx_on:
				Fx.splat(self, POTATO_POS)
			GameManager.lose_life()
			GameManager.reset_combo()
			GameManager.record_cut("FAIL")
			stage_misses += 1
			_popup("ROTTEN!  -1 LIFE", Color.ORANGE_RED,
					"never cut the green ones" if quality == "FAIL" else "too slow — press X to bin it")
			add_shake(14.0)
			AudioManager.play_sfx("splat")
			AudioManager.play_sfx("cut_miss", -6.0)
	elif quality == "MISS" or quality == "FAIL":
		potato_visual.roll_off()
		GameManager.lose_life()
		GameManager.reset_combo()
		GameManager.record_cut(quality)
		stage_misses += 1
		_popup("MISS  -1 LIFE", Color.ORANGE_RED, note)
		add_shake(10.0)
		AudioManager.play_sfx("cut_miss")
	else:
		knife.chop()
		potato_visual.split({"julienne": 4, "speed_cut": 3}.get(potato.get("mechanic", ""), 2))
		if fx_on:
			Fx.burst(self, POTATO_POS, potato_visual.body_color, 10)
			Fx.burst(self, POTATO_POS, potato_visual.flesh_color, 24 if quality == "PERFECT" else 12, 300.0)
		var base = int(potato.get("base_points", 100) * result["multiplier"])
		var points = GameManager.add_score(base, quality, result.get("quick", false))
		GameManager.add_combo()
		GameManager.record_cut(quality)
		_popup("%s  +%d" % [quality, points], _quality_color(quality), note)
		if quality == "PERFECT" and fx_on:
			Fx.ring(self, POTATO_POS)
		AudioManager.play_sfx_varied("cut_great" if quality == "PERFECT" else "cut_good", 0.04)
		_award("first_cut")
		# combo milestones
		var combo = GameManager.current_state.combo
		if combo >= 50:
			_award("combo_50")
		elif combo >= 25:
			_award("combo_25")
		if combo > 0 and combo % 10 == 0:
			AudioManager.play_sfx("combo_up")
		if potato.get("rare", false):
			var coins = int(potato.get("coin_bonus", 15))
			GameManager.current_state.coins_earned += coins
			if fx_on:
				Fx.sparkle(self, POTATO_POS)
			_popup("GOLDEN!  +%d coins" % coins, Color.GOLD)
			AudioManager.play_sfx("coin_collect")
			_award("golden_touch")

	feed_fever(quality)
	sync_opponent()

	if not GameManager.current_state.is_running:
		return
	if current_potato_index >= stage_potatoes.size():
		_schedule("stage_clear", 1.5)
	else:
		_schedule("spawn")

# One judged cut's worth of FEVER: fills the meter, starts FEVER when it is
# full, and lets a PERFECT hold a running one open.
func feed_fever(quality: String):
	if not GameManager.current_state.is_running:
		return
	if GameManager.current_state.fever_active:
		if quality == "PERFECT":
			GameManager.extend_fever(FEVER_PERFECT_BEATS * AudioManager.beat_sec())
	elif GameManager.charge_fever(quality):
		GameManager.activate_fever(FEVER_BEATS * AudioManager.beat_sec())
		AudioManager.set_layer("fever", true, 0.25)
		_popup("FEVER!  x2", Color(1.0, 0.45, 0.95), "PERFECT cuts keep it going")
		AudioManager.play_sfx("fever_start")
		_award("feeling_heat")

# Keep the duel opponent's panel current (no-op outside a session).
func sync_opponent():
	if MultiplayerManager.is_in_multiplayer:
		MultiplayerManager.broadcast_score(GameManager.current_state.score, GameManager.current_state.lives)

func _on_opponent_left():
	if GameManager.current_state.is_running:
		hud.toast("Your opponent left — finish the run!")

func _on_fever_end():
	AudioManager.set_layer("fever", false, 1.0)

func _complete_stage():
	var s = GameManager.current_state
	# Clean-stage achievement for the stage we just finished
	if stage_misses == 0:
		_award("surgical")
	match s.mode:
		"championship":
			if s.stage >= 6:
				_spawn_boss()
			else:
				# Stage-clear bonus scales with the stage; every other
				# stage also restores a lost life, so a stumble in stage 2
				# doesn't doom the stage-6 finale.
				var bonus = s.stage * 100
				s.score += bonus
				GameManager.score_changed.emit(s.score)
				var clear_text = "STAGE CLEAR  +%d" % bonus
				if s.stage % 2 == 0 and s.lives < 3:
					s.lives += 1
					GameManager.lives_changed.emit(s.lives)
					clear_text += "  +1 LIFE"
				_popup(clear_text, Color.GOLD)
				GameManager.progress_stage()
				kitchen.tier = _kitchen_tier()
				AudioManager.play_sfx("level_complete")
				_show_banner("%s" % _stage_name(s.stage))
				_next_stage()
		"endless":
			if s.stage % BOSS_EVERY == 0:
				_spawn_boss()
				return
			# Wave bonus grows the deeper you go — survival pays
			var bonus = s.stage * 50
			s.score += bonus
			GameManager.score_changed.emit(s.score)
			_popup("WAVE CLEAR  +%d" % bonus, Color.GOLD)
			GameManager.progress_stage()
			kitchen.tier = _kitchen_tier()
			AudioManager.play_sfx("level_complete")
			_show_banner("WAVE %d" % s.stage)
			_next_stage()
		_:
			GameManager.end_game(true)

# New stage: new venue, new song (faster), a bar of intro, then potatoes.
func _next_stage():
	_start_stage_music()
	_load_stage_potatoes()
	_schedule("spawn", INTRO_BEATS)

func _on_game_ended(final_score: int, victory: bool):
	# "End run" can land mid-cut: a late press must not score after the payout
	if current_minigame and is_instance_valid(current_minigame):
		current_minigame.is_active = false
		current_minigame.ended = true
	if MultiplayerManager.is_in_multiplayer:
		MultiplayerManager.broadcast_final(final_score)
	GameManager.current_state.last_victory = victory
	pending_action = ""
	_show_banner("VICTORY!" if victory else "GAME OVER")
	AudioManager.stop_music(1.2)
	AudioManager.play_sfx("victory" if victory else "game_over")
	await get_tree().create_timer(2.0).timeout
	get_tree().change_scene_to_file("res://scenes/GameOver.tscn")

# ────────────────────────────────────────────────────────
#  First-run coaching
# ────────────────────────────────────────────────────────

# One card before the very first potato a player ever cuts: the beat is the
# whole game now, so say so. The music keeps playing underneath.
func _needs_coaching() -> bool:
	return not SaveDataManager.settings.get("seen_kitchen_tutorial", false) \
			and not MultiplayerManager.is_in_multiplayer

func _show_coach_card():
	var card := PauseOverlay.new()
	card.freeze_tree = false
	card.title = "CUT ON THE BEAT"
	card.subtitle = "The kitchen runs on the music"
	card.body = ("Each potato drops in on the first beat of a bar.\n" +
		"Cut on beat 3 — when the cursor reaches the centre, right on the snare.\n" +
		"The four lamps under the track count the bar; the gold one is your cue.\n" +
		"Rotten (green) potatoes: press X to bin them. Never cut one!\n" +
		"Mouse works too: left-click cuts, right-click bins.  ESC pauses.")
	card.options = [{"id": "go", "label": "Let's cook!  [SPACE]", "key": KEY_SPACE}]
	card.chosen.connect(func(_id):
		SaveDataManager.update_setting("seen_kitchen_tutorial", true)
		card.close()
		_schedule("spawn", 2.0))
	add_child(card)

# ────────────────────────────────────────────────────────
#  Pause menu
# ────────────────────────────────────────────────────────

func _open_pause():
	if not GameManager.current_state.is_running or pending_action == "" and current_minigame == null:
		return
	pause_overlay = PauseOverlay.new()
	pause_overlay.freeze_tree = not MultiplayerManager.is_in_multiplayer
	if MultiplayerManager.is_in_multiplayer:
		pause_overlay.subtitle = "The match keeps going for your opponent!"
	pause_overlay.options = [
		{"id": "resume", "label": "Resume  [ESC]", "key": KEY_ESCAPE},
		{"id": "restart", "label": "Restart run  [R]", "key": KEY_R},
		{"id": "end", "label": "End run & bank coins  [E]", "key": KEY_E},
		{"id": "quit", "label": "Quit to menu  [Q]", "key": KEY_Q},
	]
	if MultiplayerManager.is_in_multiplayer:
		pause_overlay.options.remove_at(1)  # no restarts mid-duel
	pause_overlay.chosen.connect(_on_pause_choice)
	add_child(pause_overlay)

func _on_pause_choice(id: String):
	var overlay := pause_overlay
	pause_overlay = null
	overlay.close()
	match id:
		"restart":
			var mode: String = GameManager.current_state.mode
			GameManager.current_state.is_running = false
			GameManager.start_game(mode)
			get_tree().reload_current_scene()
		"end":
			# finish the run properly: the results screen banks the coins
			GameManager.end_game(false)
		"quit":
			GameManager.current_state.is_running = false
			AudioManager.stop_music(0.4)
			get_tree().change_scene_to_file("res://scenes/MainMenu.tscn")

# ────────────────────────────────────────────────────────
#  Feedback helpers
# ────────────────────────────────────────────────────────

# `note` is a small second line (early / late, quick-cut bonus). Popups that
# arrive together stack instead of printing on top of each other.
func _popup(text: String, color: Color, note: String = ""):
	var slot := 0
	for p in popups:
		if p.age < 0.4:
			slot += 1
	popups.append({"text": text, "note": note, "color": color, "age": 0.0, "slot": slot})

# "38 ms early", "quick +25%": what to do differently on the next one.
func timing_note(quality: String, off_beats: float, quick: bool) -> String:
	if is_nan(off_beats):
		return "too slow" if quality == "MISS" else ""
	var parts := PackedStringArray()
	if quality != "PERFECT":
		parts.append("%d ms %s" % [roundi(absf(off_beats) * AudioManager.beat_sec() * 1000.0), "late" if off_beats > 0.0 else "early"])
	if quick and quality in GameManager.FEVER_GAIN:
		parts.append("quick +25%")
	return "  ·  ".join(parts)

func _show_banner(text: String):
	banner_text = text
	banner_age = 0.0

func _quality_color(quality: String) -> Color:
	match quality:
		"PERFECT":
			return Color.GOLD
		"GREAT":
			return Color.LIGHT_GREEN
		"GOOD":
			return Color.WHITE
		_:
			return Color.ORANGE_RED

# ────────────────────────────────────────────────────────
#  Progression: themed venues, achievements, the boss
# ────────────────────────────────────────────────────────

const STAGE_NAMES = [
	"TRAINING KITCHEN", "DINNER PARTY", "STREET FOOD STALL",
	"RESTAURANT KITCHEN", "TV COOK-OFF", "WORLD CHAMPIONSHIP",
]

func _stage_name(stage: int) -> String:
	if stage >= 1 and stage <= STAGE_NAMES.size():
		return STAGE_NAMES[stage - 1]
	return "STAGE %d" % stage

func _intro_banner() -> String:
	var s = GameManager.current_state
	if s.mode == "endless":
		return "WAVE %d" % s.stage
	return _stage_name(s.stage)

# Backdrop grandeur tier (1..6) from the current stage.
func _kitchen_tier() -> int:
	return clampi(GameManager.current_state.stage, 1, 6)

# Unlock an achievement once and toast it on the HUD.
func _award(id: String):
	if SaveDataManager.unlock_achievement(id):
		var a = GameData.achievement_by_id(id)
		if hud:
			hud.achievement_toast(a.get("name", id))
		AudioManager.play_sfx("achievement")

# The championship finale: a multi-hit Colossal Spud with an HP bar. Replaces
# the old instant end_game(true). Boss handles its own swings and life loss;
# we just react to its single completion. It gets its own theme at the final
# stage's tempo, a bar of growling intro, then strikes on the kick and snare.
func _spawn_boss():
	if current_minigame:
		current_minigame.queue_free()
	pending_action = ""
	potato_visual.visible = false
	kitchen.tier = 6
	var endless: bool = GameManager.current_state.mode == "endless"
	_show_banner("A COLOSSAL SPUD APPEARS" if endless else "FINAL BOSS — COLOSSAL SPUD")
	AudioManager.play_song(boss_song(), 0.3)
	if GameManager.current_state.fever_active:
		AudioManager.set_layer("fever", true, 0.1)
	AudioManager.play_sfx("boss_roar")
	var boss := BossMinigame.new()
	boss.ctrl = self
	if endless:   # two more hits' worth of health every time it comes back
		boss.max_hp = BossMinigame.MAX_HP + 4 * (GameManager.current_state.stage / BOSS_EVERY - 1)
	current_minigame = boss
	add_child(boss)
	boss.minigame_completed.connect(_on_boss_completed)
	boss.start_minigame({"base_points": 200}, INTRO_BEATS)

func _on_boss_completed(_result: Dictionary):
	if not GameManager.current_state.is_running:
		return
	_award("boss_slayer")
	if GameManager.current_state.mode != "endless":
		GameManager.end_game(true)
		return
	# Endless goes on: a big bonus and the only way to win back a life
	var s = GameManager.current_state
	var bonus = s.stage * 200
	s.score += bonus
	GameManager.score_changed.emit(s.score)
	var text: String = "BOSS DOWN  +%d" % bonus
	if s.lives < 3:
		s.lives += 1
		GameManager.lives_changed.emit(s.lives)
		text += "  +1 LIFE"
	_popup(text, Color.GOLD)
	GameManager.progress_stage()
	kitchen.tier = _kitchen_tier()
	AudioManager.play_sfx("level_complete")
	_show_banner("WAVE %d" % s.stage)
	_next_stage()

extends Node

# Headless rules test for the kitchen: the things the auto-player smoke tests
# can't notice, because the run still finishes when they are wrong. Prints
# KITCHEN RULES OK and exits 0, or lists the failed checks and exits 1.
#
#   godot --headless res://tests/KitchenRulesTest.tscn --quit-after 6000

const SCENE = "res://scenes/Gameplay/GameplayScene.tscn"

var fails: Array[String] = []
var checks := 0

func check(ok: bool, what: String):
	checks += 1
	if not ok:
		fails.append(what)
		print("  FAIL: ", what)

func _ready():
	AudioManager.debug_time_scale = 3.0
	SaveDataManager.settings["seen_kitchen_tutorial"] = true
	get_tree().create_timer(40.0).timeout.connect(func():
		print("KITCHEN RULES FAIL (timeout)")
		get_tree().quit(1))
	_scoring()
	await _fever()
	await _lamps()
	_duel_potatoes()
	await _late_press()
	await _endless_boss()
	await _boss_hits_back()
	await _duel_session()
	if fails.is_empty():
		print("KITCHEN RULES OK — %d checks" % checks)
	else:
		print("KITCHEN RULES FAIL — %d of %d checks" % [fails.size(), checks])
	get_tree().quit(0 if fails.is_empty() else 1)

func _open(mode: String, stage: int = 1) -> Node:
	GameManager.start_game(mode)
	GameManager.current_state.stage = stage
	var g = load(SCENE).instantiate()
	add_child(g)
	return g

func _close(g: Node):
	GameManager.current_state.is_running = false
	g.queue_free()
	await get_tree().process_frame

func _until(cond: Callable, ms: int = 6000) -> bool:
	var t0 := Time.get_ticks_msec()
	while not cond.call():
		if Time.get_ticks_msec() - t0 > ms:
			return false
		await get_tree().process_frame
	return true

func _scoring():
	GameManager.start_game("championship")
	var slow := GameManager.add_score(100, "GREAT", false)
	var quick := GameManager.add_score(100, "GREAT", true)
	check(quick == int(slow * 1.25), "only quick cuts earn the +25%% (%d vs %d)" % [quick, slow])

func _fever():
	GameManager.start_game("championship")
	var n := 0
	while not GameManager.charge_fever("PERFECT") and n < 100:
		n += 1
	check(n == 9, "ten PERFECTs fill the FEVER meter (took %d)" % (n + 1))
	GameManager.charge_fever("MISS")
	check(GameManager.current_state.fever_charge == GameManager.FEVER_FULL / 2, "a miss spills half the meter")
	GameManager.activate_fever(0.25)
	check(GameManager.current_state.fever_charge == 0, "FEVER empties the meter, so it has to be earned again")
	# a run that ends in FEVER must not cut the next run's FEVER short
	GameManager.start_game("championship")
	check(not GameManager.current_state.fever_active, "a new run starts without FEVER")
	GameManager.activate_fever(1.0)
	await get_tree().create_timer(0.5).timeout
	check(GameManager.current_state.fever_active, "an old run's FEVER timer does not end this one")
	check(await _until(func(): return not GameManager.current_state.fever_active, 2000), "FEVER runs out")

# The gold lamps must sit on the beats where the cursor really is centred.
func _lamps():
	var golden := GameData.potato_by_id("golden")
	var cases := [[SliceMinigame.new(), {}, [2, 6]], [SliceMinigame.new(), golden, [1, 3]],
			[SpeedCutMinigame.new(), {}, [1, 3]], [JulienneMinigame.new(), {}, [2]]]
	AudioManager.play_song({"style": "lofi", "bpm": 120.0, "seed": 1})
	for c in cases:
		var mg: MinigameBase = c[0]
		add_child(mg)
		mg.start_minigame(c[1], 0.0)
		mg.is_active = false
		for b in c[2]:
			mg.beat_origin = AudioManager.music_beat() - b
			check(absf(mg.sweep_cursor() - 0.5) < 0.02 and absf(mg.sweep_offset()) < 0.05,
					"%s is centred on beat %d" % [mg.get_script().resource_path.get_file(), b + 1])
		mg.beat_origin = AudioManager.music_beat() - (c[2][0] + 0.1)
		check(mg.sweep_offset() > 0.0, "a cut after the beat reads as late")
		mg.queue_free()
	await get_tree().process_frame

# Two players with different farms must roll the same potatoes from one seed.
func _duel_potatoes():
	var strains: Dictionary = SaveDataManager.farm["up"]["strains"]
	var keep := strains.duplicate()
	var rolls := []
	for tier in [0, 10]:
		for c in strains:
			strains[c] = tier
		if strains.is_empty() and tier > 0:
			strains["russet"] = tier
		MultiplayerManager.is_in_multiplayer = true
		MultiplayerManager.session_seed = 4242
		var g := _open("championship", 6)
		var ids := []
		for stage in 3:
			g._load_stage_potatoes()
			ids.append_array(g.stage_potatoes.map(func(p): return p["id"]))
		rolls.append(ids)
		GameManager.current_state.is_running = false
		g.free()
		MultiplayerManager.leave_game()
	SaveDataManager.farm["up"]["strains"] = keep
	check(rolls[0] == rolls[1], "a duel's potatoes don't depend on your farm")

# Ending a run mid-cut must not leave a potato you can still score with.
func _late_press():
	var g := _open("championship")
	check(await _until(func(): return g.current_minigame != null and g.current_minigame.landed()), "a potato lands")
	GameManager.end_game(false)
	check(not g.current_minigame.is_active, "the cut is dead once the run has ended")
	await _close(g)

func _endless_boss():
	var g := _open("endless", 5)
	GameManager.current_state.lives = 2
	g._complete_stage()
	check(g.current_minigame is BossMinigame, "Endless meets a boss after wave 5")
	if g.current_minigame is BossMinigame:
		g.current_minigame.boss_hp = 1
		await _until(func(): return g.current_minigame.beats() >= 0.0)
		await _until(func(): return absf(g.current_minigame.cursor - 0.5) < 0.03)
		g.current_minigame._on_primary_input()
		var s = GameManager.current_state
		check(s.is_running and s.stage == 6 and s.lives == 3, "beating it gives a life back and Endless goes on")
		var back := func(): return is_instance_valid(g.current_minigame) and not g.current_minigame is BossMinigame and g.potato_visual.visible
		check(await _until(back), "potatoes come back after the boss")
	await _close(g)

func _boss_hits_back():
	var g := _open("championship", 6)
	g._spawn_boss()
	check(await _until(func(): return GameManager.current_state.lives == 2), "ignoring the boss costs a life")
	await _close(g)

func _duel_session():
	check(MultiplayerManager.host_game() == OK, "a duel can be hosted")
	check(MultiplayerManager.host_game() == OK, "and re-hosted without leaking the old session")
	MultiplayerManager.linked = true
	MultiplayerManager._on_peer_disconnected(2)
	check(MultiplayerManager.opponent_left and not MultiplayerManager.linked, "a rival who quits mid-run forfeits")
	MultiplayerManager.opponent_score = 999
	MultiplayerManager.opponent_done = true
	var menu = load("res://scenes/MainMenu.tscn").instantiate()
	add_child(menu)
	check(not MultiplayerManager.is_in_multiplayer and MultiplayerManager.opponent_score == 0
			and not MultiplayerManager.opponent_done, "the main menu ends the duel session")
	menu.queue_free()
	await get_tree().process_frame

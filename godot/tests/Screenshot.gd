extends Node

# Captures the game's screens as PNGs for visual review: the menu, every
# kitchen mechanic, a cut mid-split, a miss, the boss, results, farm and town.
# Not a test (it checks nothing), but run it after touching any drawing code:
#
#   SHOT_DIR=/tmp/shots XDG_DATA_HOME=$(mktemp -d) xvfb-run -a -s "-screen 0 1280x720x24" \
#     godot --rendering-driver opengl3 --audio-driver Dummy --path . res://tests/Screenshot.tscn

const KITCHEN = [["russet", 1], ["yukon_gold", 1], ["red", 2], ["purple", 2], ["fingerling", 3],
		["king_edward", 4], ["rotten", 5], ["golden", 6]]

var out := "/tmp"

func _ready():
	if OS.has_environment("SHOT_DIR"):
		out = OS.get_environment("SHOT_DIR")
	DirAccess.make_dir_recursive_absolute(out)
	SaveDataManager.settings["seen_kitchen_tutorial"] = true
	SaveDataManager.settings["sound_prompted"] = true
	SaveDataManager.settings["screen_shake"] = false
	await _scene("res://scenes/MainMenu.tscn", "menu", 0.8)
	for k in KITCHEN:
		await _kitchen(k[0], k[1])
	await _boss()
	GameManager.start_game("championship")
	GameManager.current_state.score = 14280
	GameManager.current_state.perfect = 9
	GameManager.current_state.great = 5
	GameManager.end_game(true)
	GameManager.current_state.last_victory = true
	await _scene("res://scenes/GameOver.tscn", "results", 2.2)
	await _scene("res://scenes/Farm/FarmScene.tscn", "farm", 1.0)
	await _scene("res://scenes/Town/TownScene.tscn", "town", 1.0)
	get_tree().quit()

func _open(stage: int) -> Node:
	GameManager.start_game("championship")
	var s = GameManager.current_state
	s.stage = stage
	s.lives = 2
	s.score = 4280
	s.combo = 7
	s.fever_charge = 26
	var g = load("res://scenes/Gameplay/GameplayScene.tscn").instantiate()
	add_child(g)
	return g

func _close(g: Node):
	GameManager.current_state.is_running = false
	g.queue_free()
	await get_tree().process_frame

func _beat(g: Node, b: float):
	while g.current_minigame == null or g.current_minigame.beats() < b:
		await get_tree().process_frame

func _kitchen(id: String, stage: int):
	var g := _open(stage)
	g.stage_potatoes[0] = GameData.potato_by_id(id).duplicate()
	await _beat(g, 1.6)
	if id == "purple":
		g.current_minigame._on_primary_input()
		await _beat(g, 3.4)
	await _snap("kitchen_" + id)
	if id in ["russet", "king_edward"]:   # a cut, mid-split
		await _beat(g, 2.0)
		g.current_minigame._on_primary_input()
		if id == "king_edward":
			await _beat(g, 4.0)
			g.current_minigame._on_primary_input()
		await get_tree().create_timer(0.22).timeout
		await _snap("cut_" + id)
	elif id == "red":                     # a wild swing
		await _beat(g, 3.0)
		g.current_minigame._on_primary_input()
		await get_tree().create_timer(0.4).timeout
		await _snap("miss")
	await _close(g)

func _boss():
	var g := _open(6)
	g._spawn_boss()
	GameManager.activate_fever(6.0)
	await _beat(g, 0.0)
	g.current_minigame._on_primary_input()
	g.current_minigame.boss_hp = 2
	await _beat(g, 1.4)
	await _snap("boss")
	await _close(g)

func _scene(path: String, shot: String, wait: float):
	var c = load(path).instantiate()
	add_child(c)
	await get_tree().create_timer(wait).timeout
	await _snap(shot)
	c.queue_free()
	await get_tree().process_frame

func _snap(shot: String):
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(out.path_join(shot + ".png"))
	print("saved ", shot)

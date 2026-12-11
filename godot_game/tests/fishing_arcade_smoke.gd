extends SceneTree

const GameScene := preload("res://game.tscn")
const Fishing := preload("res://runtime/fishing.gd")
const Phase := Fishing.Phase
var game
var checks := 0
var failures: Array[String] = []

func _initialize() -> void:
	call_deferred("run")

func need(value: bool, label: String) -> bool:
	checks += 1
	if not value:
		failures.append(label)
		push_error("Fishing arcade: " + label)
	return value

func ticks(n: int) -> void:
	for _i in n:
		await physics_frame

func pointer(pressed: bool, point := Vector2(160, 114)) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = pressed
	event.position = point * Vector2(root.size) / Vector2(320, 240)
	event.global_position = event.position
	Input.parse_input_event(event)

func tap(point := Vector2(160, 114)) -> void:
	pointer(true, point)
	pointer(false, point)

func button(id: String) -> void:
	var target: Button = game.ui.fishing_hud.action_buttons.get(id)
	if not need(is_instance_valid(target), "button present: " + id):
		return
	tap(target.get_global_rect().get_center())
	await ticks(2)

func until(wanted: Array, n: int) -> bool:
	for _i in n:
		if is_instance_valid(game.fishing) and game.fishing.phase in wanted:
			return true
		await physics_frame
	return false

func capture(file: String) -> void:
	var folder := OS.get_environment("JJANG_FISHING_ARCADE_CAPTURE")
	if folder.is_empty():
		return
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	need(is_instance_valid(image) and image.get_size() == Vector2i(640, 480) and image.save_png(folder.path_join(file + ".png")) == OK,
		"640×480 " + file + " screenshot")

func enter_pond() -> bool:
	game.player.position = Vector2(752, 2304)
	await ticks(4)
	tap(game._world_to_hud(Vector2(752, 2304)))
	await ticks(3)
	if not need(game.vm.top_id == "ev_jjangpu_fishing" and game.vm.prompt == "choice", "real field trigger"):
		return false
	game.ui.yes.pressed.emit()
	if not need(await until([Phase.LOBBY], 360), "real authored event opens the standalone setup"):
		return false
	await ticks(9)
	return true

func launch(frames: int) -> bool:
	pointer(true, Vector2(155, 103))
	await ticks(frames)
	need(game.fishing.charging, "single pointer charges")
	pointer(false, Vector2(155, 103))
	return need(await until([Phase.WAIT], 170), "releasing casts to the water")

func cast(frames: int, zone: String) -> bool:
	if not await launch(frames):
		return false
	var f: Fishing = game.fishing
	if not need(f.arc_target != null and f.arc_target.species["zone"] == zone, "actual cast targets " + zone):
		return false
	var band := Fishing.ZONES.find(zone) + 2
	var low := f.cast_axis(Fishing.DEPTH_MARKS[band])
	var high := f.cast_axis(Fishing.DEPTH_MARKS[band + 1])
	var first := f.arc_target.pos
	tap()
	await ticks(3)
	need(f.phase == Phase.WAIT, "early tap is ignored")
	var travel := 0.0
	var contained := true
	for i in 30:
		var at := f.arc_target.pos
		travel = maxf(travel, first.distance_to(at))
		contained = contained and (at.distance_to(f.bobber) <= 15.0 and at.dot(f.cast_dir) >= low - 0.01 and at.dot(f.cast_dir) <= high + 0.01)
		await physics_frame
	need(contained and travel > 4.0, "fish swims visibly and stays near the float inside its depth")
	return need(await until([Phase.BITE], 175), "real bite cue after local swimming")

func reel(zone: String, take_shot := false) -> bool:
	tap()
	await ticks(1)
	if not need(game.fishing.phase == Phase.REEL, "tap the bite to hook"):
		return false
	var first_tug: float = game.fishing.struggle_at
	var varied := false
	var pauses := 0
	var prior := Phase.REEL
	var pulls := 0
	for i in 1750:
		var phase: int = game.fishing.phase
		if phase in [Phase.WON, Phase.LOST]:
			break
		if phase == Phase.STRUGGLE and prior != Phase.STRUGGLE:
			pauses += 1
			if take_shot and pauses == 1:
				await capture("03-sweat")
		if phase == Phase.REEL and prior == Phase.STRUGGLE:
			varied = varied or not is_equal_approx(game.fishing.struggle_at, first_tug)
		prior = phase
		if phase == Phase.REEL and i % 12 == 0:
			tap()
			pulls += 1
		await physics_frame
	need(pulls >= {"small": 10, "big": 14, "special": 18}[zone], "slower reeling for " + zone)
	if zone == "special":
		need(pauses > 1 and varied, "special needs repeated varied tugs")
	return need(game.fishing.phase == Phase.WON, "deliberate taps and pauses land " + zone)

func collect(frames: int, zone: String, show_fx := false) -> bool:
	if not await cast(frames, zone):
		return false
	if show_fx:
		await capture("02-bite")
	if not await reel(zone, show_fx):
		return false
	await ticks(15)
	need(game.player.ground_jump > 3.0, "character really jumps during success, not just UI")
	need(not game.ui.fishing_hud.action_buttons.has("next"), "celebration survives accidental extra taps")
	if show_fx:
		await capture("04-cheer")
	await ticks(47)
	need(is_zero_approx(game.player.ground_jump), "character lands after the celebration")
	if show_fx:
		await capture("05-catch")
	return true

func run() -> void:
	var file := OS.get_environment("JJANG_GODOT_TEST_SAVE")
	if file.is_empty() or not file.get_file().begins_with("jjang-smoke-") or FileAccess.file_exists(file) or FileAccess.file_exists(file + ".prefs"):
		push_error("Provide an empty isolated jjang-smoke-* save.")
		quit(3)
		return
	root.size = Vector2i(640, 480)
	game = GameScene.instantiate()
	root.add_child(game)
	game.startup_phase = 2
	game.vm.abort()
	game.session["gamestart"] = 2
	game.session["field_boot_ready"] = 1
	game.save_data["mainprogress"] = "010200"
	game.save_data["progress_flower1_1"] = 1009
	game.save_data["fishing_records"] = {"jjangpu_water1:easy": [{"score": 99999}]}
	game.save_data["fishing_journal"] = {"crucian": {"count": 2, "best_cm": 20}}
	need(game.load_map("bg_jjangpu", [752, 2304]), "loads real outdoor map")
	if not await enter_pond():
		quit(1)
		return
	var fish: Fishing = game.fishing
	need(fish.arcade and fish.mode == "free" and fish.difficulty == "easy", "default free and forgiving")
	need(fish.bite_window() == 2.6 and fish.best == 0 and fish.journal.has("crucian"), "old journal preserved while obsolete score is excluded")
	var min_fight := {"small": 4.0, "big": 4.0, "special": 4.0}
	var max_fight := {"small": 0.0, "big": 0.0, "special": 0.0}
	var count := {"small": 0, "big": 0, "special": 0}
	var score_ids: Dictionary = {}
	for value in fish.fish_catalog():
		var spec: Dictionary = value
		var zone: String = spec["zone"]
		count[zone] += 1
		min_fight[zone] = minf(min_fight[zone], spec["fight"])
		max_fight[zone] = maxf(max_fight[zone], spec["fight"])
		score_ids[spec["id"]] = int(spec["score"])
	need(count == {"small": 16, "big": 12, "special": 4} and score_ids.size() == 32, "32 distinct authored species and scores")
	need(max_fight["small"] <= min_fight["big"] and max_fight["big"] < min_fight["special"], "nonoverlapping resistance grades")
	var depths := [0.0, 0.3, 0.3999, 0.40, 0.6999, 0.70, 0.7999, 0.80, 1.0, 1.01]
	var zones := ["", "", "", "small", "small", "special", "special", "big", "big", ""]
	for i in depths.size():
		need(fish.pick_arcade_species(depths[i]).get("zone", "") == zones[i], "depth boundary %.4f" % depths[i])
	var seen: Dictionary = {}
	fish.rng.seed = 1729
	for depth in [0.56, 0.75, 0.91]:
		for i in 250:
			seen[fish.pick_arcade_species(depth)["id"]] = true
	need(seen.size() == 32, "all species reachable in free fishing")
	need(Fishing.fish_sprite_path({"id": "crucian"}) == "images/object/fishing_fish/crucian.png", "drop-in artwork filename")
	need(Fishing.fish_texture(game.data, {"id": "crucian", "sprite": "assets/images/ui/speechbubble04/speechbubble04_0.png"}) != null,
		"explicit replacement PNG resolves in the packed game")
	need(Fishing.fish_sprite_path({"id": "carp", "sprite": "images/../object/test.png"}) == "images/object/fishing_fish/carp.png", "override remains inside the image folder")
	await capture("01-lobby")
	await button("log")
	for i in 3:
		await button("log_next")
	need(fish.phase == Phase.LOG and fish.log_page == 3 and game.ui.fishing_hud.action_buttons["log_next"].disabled, "all four catalog pages have reachable buttons")
	await capture("08-diary")
	await button("log_prev")
	need(fish.log_page == 2, "log pages go both directions")
	await button("back")
	await button("ranks")
	need(fish.phase == Phase.RANKS, "ranks accessible from lobby")
	await button("back")
	await button("mode")
	await button("start")
	pointer(true)
	await ticks(25)
	need(fish.charging and fish.power_now() >= 0.70 and fish.power_now() < 0.80, "faster gauge retains a playable special band")
	await capture("09-special-gauge")
	fish.charge = Fishing.CAST_MAX_HOLD
	need(fish.power_now() == 1.0 and not fish.charge_overflow(), "exactly 100 percent remains castable")
	await ticks(40)
	need(fish.phase == Phase.CHARGE and fish.charge_overflow() and fish.casts == 0, "overcharging never auto-casts")
	pointer(false)
	await ticks(3)
	need(fish.phase == Phase.CHARGE and not fish.charging and fish.casts == 0 and fish.overcharged_last, "overcharge release cancels without a penalty")
	if not await collect(16, "small", true):
		quit(1)
		return
	var variety: String = fish.last_catch["id"]
	need(fish.catches == 1 and fish.points > 0 and not fish.round_ended(), "catch gives points without prematurely ending the round")
	need(not game.save_data.has("progress_fishing_win"), "standalone does not advance story")
	await button("next")
	if not await collect(26, "special") or fish.catches != 2:
		quit(1)
		return
	await button("next")
	if not await collect(36, "big"):
		quit(1)
		return
	var key := "jjangpu_water1:easy:v2"
	need(fish.casts == 3 and fish.catches == 3 and fish.cast_bonus() == 180 and fish.round_recorded, "three catches in three casts save the efficiency bonus")
	need(game.save_data["fishing_records"][key].size() == 1 and game.save_data["fishing_records"][key][0]["score"] == fish.points + 180, "total, including bonus, drives the ranks")
	await button("next")
	need(fish.phase == Phase.SUMMARY and fish.board[0]["casts"] == 3, "summary uses saved result")
	await capture("06-results")
	await button("ranks")
	await capture("07-ranks")
	await button("back")
	await button("lobby")
	await button("difficulty")
	await button("start")
	for i in 4:
		if not await launch(4):
			quit(1)
			return
		need(fish.arc_target == null and fish.fish_pool.is_empty(), "shallow cast has neither fish nor shadows")
		need(await until([Phase.LOST], 100) and fish.result_reason.begins_with("얕은"), "shallow cast resolves without a bite")
		await ticks(37)
		await button("next")
	if not await cast(26, "special"):
		quit(1)
		return
	tap()
	need(await until([Phase.STRUGGLE], 170), "hard special deliberately fought")
	# Ignore the pause badge long enough to snap the line. If a brief tug
	# ends first, keep tapping through the next separate struggle.
	for i in 480:
		if fish.phase == Phase.LOST:
			break
		if fish.phase == Phase.STRUGGLE and i % 8 == 0:
			tap()
		await physics_frame
	need(fish.phase == Phase.LOST and fish.result_reason.begins_with("줄이"), "ignored pauses snap the line")
	need(fish.casts == 5 and fish.round_ended() and fish.cast_bonus() == 0, "five attempts cap a failed round without bonus")
	need(not game.save_data["fishing_records"].has("jjangpu_water1:hard:v2"), "zero-point round does not pollute the other difficulty")
	await ticks(37)
	await button("next")
	await button("exit")
	await ticks(130)
	need(not is_instance_valid(game.fishing) and not game.ui.fishing_hud.visible, "exit returns to the field")
	var pref: Variant = JSON.parse_string(FileAccess.get_file_as_string(file + ".prefs"))
	if need(pref is Dictionary, "records and journal persist independently"):
		need(pref["fishing_journal"].has(variety) and pref["fishing_records"][key].size() == 1
			and pref["fishing_records"].has("jjangpu_water1:easy"), "new rank and journal saved; old records remain untouched")
	game.sfx.set_enabled(false)
	game.queue_free()
	await process_frame
	await process_frame
	game = GameScene.instantiate()
	root.add_child(game)
	need(game.save_data.get("fishing_journal", {}).has(variety)
		and game.save_data.get("fishing_records", {}).has(key), "fresh game restores fishing prefs")
	game.queue_free()
	await process_frame
	await process_frame
	print("JJANG_FISHING_ARCADE checks=", checks, " failures=", failures)
	quit(0 if failures.is_empty() else 1)

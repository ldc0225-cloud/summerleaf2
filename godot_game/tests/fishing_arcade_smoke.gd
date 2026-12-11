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

func cast(frames: int) -> bool:
	pointer(true, Vector2(155, 103))
	await ticks(frames)
	need(game.fishing.charging, "a single pointer charges")
	pointer(false, Vector2(155, 103))
	if not need(await until([Phase.WAIT], 160), "release casts and enters wait"):
		return false
	tap()
	await ticks(3)
	need(game.fishing.phase == Phase.WAIT, "tapping at the tease does not waste the cast")
	return need(await until([Phase.BITE], 185), "every cast gets a bite within three seconds")

func reel() -> bool:
	tap()
	await ticks(1)
	need(game.fishing.phase == Phase.REEL, "tap at real bite hooks the fish")
	var saw_stop := false
	for i in 1000:
		if game.fishing.phase in [Phase.WON, Phase.LOST]:
			break
		if game.fishing.phase == Phase.STRUGGLE:
			saw_stop = true
		if game.fishing.phase == Phase.REEL and i % 10 == 0:
			tap()
		await physics_frame
	if game.fishing.cast_power >= 0.70:
		need(saw_stop, "long cast creates a real pause in the tug-of-war")
	return need(game.fishing.phase == Phase.WON, "patient repeated taps land the fish")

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
	need(game.load_map("bg_jjangpu", [752, 2304]), "loads real outdoor map")
	if not await enter_pond():
		quit(1)
		return
	var fish: Fishing = game.fishing
	need(fish.arcade and fish.mode == "free" and fish.difficulty == "easy", "default free and forgiving")
	need(fish.bite_window() > 2.0 and not game.options_button.visible, "generous opening and no field controls")
	need(fish.fish_catalog().size() == 8 and fish.journal.is_empty(), "catalog starts with eight hidden species")
	var discovered: Dictionary = {}
	fish.rng.seed = 1729
	for spot in 3:
		for _i in 120:
			var candidate := fish.pick_arcade_species([0.0, 0.5, 1.0][spot])
			discovered[candidate["id"]] = true
	need(discovered.size() == 8, "JSON catalog weights can select all species across three spots")
	await capture("01-menu")
	await button("log")
	need(fish.phase == Phase.LOG, "opens discovery log")
	await button("back")
	await button("mode")
	await button("difficulty")
	need(fish.mode == "cup" and fish.difficulty == "hard" and fish.bite_window() < 2.0, "menu controls choose cup and harder bite")
	await button("start")
	need(fish.phase == Phase.CHARGE and fish.casts == 0, "begin with zero attempts")
	if not await cast(4):
		quit(1)
		return
	var near := fish.line_to.x
	var variety: String = fish.hooked.species["id"]
	var predict := fish.pick_arcade_species(0.0)
	fish.rng.seed = 221
	need(fish.pick_arcade_species(0.0)["id"] == predict["id"], "competition catch choice is independent from animation RNG")
	await capture("02-bite")
	if not await reel():
		quit(1)
		return
	await capture("03-pop")
	await ticks(38)
	await capture("04-catch")
	need(fish.catches == 1 and fish.points > 0 and fish.journal[variety]["count"] == 1, "catch gives score and one discovery")
	need(not game.save_data.has("progress_fishing_win"), "standalone has no impact on story win flag")
	await button("next")

	if not await cast(30):
		quit(1)
		return
	await ticks(117)
	need(fish.phase == Phase.LOST and fish.casts == 2 and fish.catches == 1 and fish.streak == 0, "missed bite spends just one attempt")
	await capture("05-escape")
	await ticks(30)
	await button("next")

	if not await cast(29) or not await reel():
		quit(1)
		return
	await ticks(40)
	await button("next")

	if not await cast(60):
		quit(1)
		return
	need(fish.line_to.x > near + 50.0, "hold casts much farther than a tap")
	need(Fishing.fishing_spots(fish.hooked.species).has(2) and fish.hooked.species["id"] != "crucian",
		"long casts actually select the deep-water pool")
	tap()
	need(await until([Phase.STRUGGLE], 120), "deep fish pulls against the line")
	await capture("06-struggle")
	for i in 64:
		if fish.phase != Phase.STRUGGLE:
			break
		if i % 8 == 0:
			tap()
		await physics_frame
	need(fish.phase == Phase.LOST and fish.result_reason.begins_with("줄이"), "ignoring the pause cue strains and breaks the line")
	await ticks(40)
	await button("next")

	if not await cast(60) or not await reel():
		quit(1)
		return
	await ticks(39)
	need(fish.casts == 5 and fish.catches == 3 and fish.new_best and fish.round_recorded,
		"finishing five attempts stores a record, including misses")
	need(game.save_data["fishing_records"].get("jjangpu_water1:hard", []).size() == 1
		and not game.save_data["fishing_records"].has("jjangpu_water1:easy"),
		"hard records are separate and cannot duplicate")
	await button("next")
	need(fish.phase == Phase.SUMMARY and fish.board[0]["score"] == fish.points, "summary shows real results and local leaderboard")
	await capture("07-results")
	await button("log")
	await capture("08-diary")
	await button("back")
	need(fish.phase == Phase.SUMMARY, "log returns to results")
	await button("exit")
	await ticks(130)
	need(not is_instance_valid(game.fishing) and not game.ui.fishing_hud.visible and game.camera_target == "player",
		"exit returns to the field and hides UI")
	var pref: Variant = JSON.parse_string(FileAccess.get_file_as_string(file + ".prefs"))
	if need(pref is Dictionary, "records and collection persisted independently"):
		need(pref["fishing_journal"][variety]["count"] >= 1 and pref["fishing_setup"]["mode"] == "cup"
			and pref["fishing_records"]["jjangpu_water1:hard"].size() == 1, "saved catch, selected settings and one record")
	if not await enter_pond():
		quit(1)
		return
	need(game.fishing.journal.has(variety) and game.fishing.best > 0 and game.fishing.mode == "cup", "replay has remembered collection and records")
	await button("mode")
	await button("difficulty")
	await button("start")
	if not await cast(4) or not await reel():
		quit(1)
		return
	await ticks(40)
	await button("next")
	need(game.fishing.phase == Phase.CHARGE and game.fishing.mode == "free" and game.fishing.casts == 1,
		"free fishing remains open without awarding a competition record")
	game.queue_free()
	await process_frame
	await process_frame
	game = GameScene.instantiate()
	root.add_child(game)
	need(game.save_data.get("fishing_journal", {}).has(variety)
		and game.save_data.get("fishing_records", {}).has("jjangpu_water1:hard"),
		"a newly loaded game restores its separate preferences")
	game.queue_free()
	await process_frame
	await process_frame
	print("JJANG_FISHING_ARCADE checks=", checks, " failures=", failures)
	quit(0 if failures.is_empty() else 1)

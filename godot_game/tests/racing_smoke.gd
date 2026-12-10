extends SceneTree
const Game := preload("res://game.tscn")
const Racing := preload("res://runtime/racing.gd")
const Session := preload("res://runtime/race_session.gd")
var game
var checks := 0
var failures: Array[String] = []
var door := Vector2(814, 2302)

func _initialize() -> void:
	call_deferred("run")

func need(ok: bool, label: String) -> bool:
	checks += 1
	if not ok:
		failures.append(label)
		push_error(label)
	return ok

func step(n: int) -> void:
	for _i in n:
		var fade: Tween = game.ui.fade_tween
		if fade != null and fade.is_valid():
			fade.pause()
			fade.custom_step(1.0 / 60.0)
		game._physics_process(1.0 / 60.0)

func pad(code: JoyButton) -> void:
	var event := InputEventJoypadButton.new()
	event.button_index = code
	event.pressed = true
	game._unhandled_input(event)

func enter_via_door(yes: bool) -> void:
	game.player.position = door
	game.prior_zones.clear()
	game.action()
	for _i in 520:
		if game.vm.prompt == "choice":
			game.vm.confirm(yes)
		elif game.vm.prompt == "talk":
			game.vm.confirm()
		step(1)
		if not game.vm.active():
			break

func exit_racing() -> void:
	for _i in 320:
		step(1)
		if game.racing == null and not game.vm.active():
			break

func start_solo(activity: Racing, course_index := 0) -> void:
	pad(JOY_BUTTON_A)
	need(activity.page == Racing.Page.CHARACTER, "controller opens record character picker")
	pad(JOY_BUTTON_A)
	need(activity.page == Racing.Page.TRACK, "character picker opens authored circuits")
	activity.rows[course_index].pressed.emit()
	activity.rows[0].pressed.emit()
	need(activity.page == Racing.Page.CONFIRM and activity.laps == 1, "lap picker accepts original one lap option")
	activity.rows[0].pressed.emit()

func run_competition() -> void:
	enter_via_door(true)
	var race: Racing = game.racing
	if not need(is_instance_valid(race), "can re-enter after time trial"):
		return
	race.rows[3].pressed.emit()
	need(race.page == Racing.Page.OPTIONS and race.show_minimap, "race options open from menu")
	race.rows[0].pressed.emit()
	race.rows[1].pressed.emit()
	need(not race.show_minimap and race.quality == "low", "options change minimap and raster quality")
	race.rows[2].pressed.emit()
	race.rows[1].pressed.emit()
	need(race.versus and race.pick_slot == 0, "competitive menu starts first selection")
	for i in 3:
		need(race.pick_slot == i and race._choices().size() == race.roster.size() - i, "versus selects distinct players for each lane")
		race.rows[0].pressed.emit()
	race.rows[0].pressed.emit()
	race.rows[0].pressed.emit()
	need(race.page == Racing.Page.DIFFICULTY, "competition includes difficulty screen")
	race.rows[0].pressed.emit()
	race.rows[0].pressed.emit()
	if not need(race.session != null and race.session.riders.size() == 3 and race.session.extras != null, "three racers and track extras enter the actual activity"):
		return
	need(race.race_view.ground_raster.size == Vector2i(160, 120) and not race.race_view.minimap_enabled,
		"low quality reduces only GPU ground raster and hides minimap")
	# Exercise the public touch entry in the original race, with the racers
	# beside one another in the same controlled scenario on every run.
	step(182)
	for i in 3:
		var rider = race.session.riders[i]
		rider.s = [370.0, 372.0, 560.0][i]
		rider.lane_target = [-1, 0, 1][i]
		rider.lane = rider.lane_target
		rider.refresh_position()
		race.session.extras.ai_times[i] = 0.5
	for attempt in 4:
		for pressed in [true, false]:
			var touch := InputEventMouseButton.new()
			touch.position = Vector2(250, 182)
			touch.button_index = MOUSE_BUTTON_LEFT
			touch.pressed = pressed
			game._unhandled_input(touch)
		step(1)
		if attempt < 3:
			need(race.session.riders[0].lane_target == -1 and race.banner.text.contains("%d/4" % [attempt + 1]),
				"one press/release increments pressure once and shows feedback")
	need(race.session.riders[0].lane_target == 0 and race.session.riders[1].lane_target == 1 and race.banner.text.contains("자리를 밀었어요"),
		"four one-touch inputs through the race move both riders and show the result")
	var capture := OS.get_environment("JJANG_RACE_VERSUS_SCREENSHOT")
	if not capture.is_empty():
		step(300)
		for _frame in 40:
			await process_frame
		await RenderingServer.frame_post_draw
		var frame := root.get_texture().get_image()
		need(frame != null and frame.save_png(capture) == OK, "renders three racers and live competitive rankings")

	for _i in 5500:
		step(1)
		if race.page == Racing.Page.FINISH:
			break
	need(race.page == Racing.Page.FINISH and race.session.winner >= 0 and not race.heading.text.is_empty(),
		"competition ends on first finisher and shows rank")
	need(game.save_data.get("racing_records", {}).size() == 1, "competing does not overwrite time-trial records")
	race.rows[1].pressed.emit()
	exit_racing()
	need(game.racing == null and game.map_id == "bg_jjangpu", "competitive race returns to town")

func run() -> void:
	var save := OS.get_environment("JJANG_GODOT_TEST_SAVE")
	if save.is_empty() or not save.get_file().begins_with("jjang-smoke-"):
		quit(3)
		return
	game = Game.instantiate()
	root.add_child(game)
	game.set_physics_process(false)
	game.smoke_mode = false
	game.startup_phase = 2
	game.session["gamestart"] = 2
	game.session["field_boot_ready"] = 1
	game.save_data["mainprogress"] = "010200"
	game.vm.abort()
	game.ui.set_fade(0.0, 0.0)
	game.load_map("bg_jjangpu", door)
	game.place({"target":"dani_k","pos":[780,2300]})
	game.follow({"follower":"dani_k","leader":"player"},true)
	enter_via_door(false)
	need(game.map_id == "bg_jjangpu" and not is_instance_valid(game.racing), "declining original door stays in town")
	enter_via_door(true)
	if not need(is_instance_valid(game.racing) and game.map_id == "bg_circurt01" and not game.vm.active(), "accepting original event opens circuit menu"):
		quit(1)
		return
	game.save_data["progress_status"] = "친구들에게 돌아가요."
	var race: Racing = game.racing
	var skin := str(game.player.actor_id)
	need(race.courses == ["bg_circurt01","bg_circurt02"], "menu resolves editor circuit aliases")
	need(not game.write_save() and not game.actor_list("dani_k")[0].visible, "party and field saves paused in racing")
	start_solo(race)
	if not need(race.page == Racing.Page.RUN and race.session.state == Session.State.COUNTDOWN and not game.output.visible, "countdown covers old field without rendering it twice"):
		quit(1)
		return
	step(182)
	need(race.session.state == Session.State.RACING, "countdown unlocks lane controls")
	pad(JOY_BUTTON_DPAD_LEFT)
	need(race.session.riders[0].lane_target == -1, "controller selects left lane")
	var tap := InputEventMouseButton.new()
	tap.position = Vector2(250, 181)
	tap.pressed = true
	tap.button_index = MOUSE_BUTTON_LEFT
	game._unhandled_input(tap)
	need(race.session.riders[0].lane_target == 0, "tapping right-hand lane selects adjacent lane")
	pad(JOY_BUTTON_START)
	var time := race.session.elapsed
	step(20)
	need(race.page == Racing.Page.QUIT and race.session.elapsed == time, "quit asks and pauses clock")
	pad(JOY_BUTTON_B)
	need(race.page == Racing.Page.RUN, "cancel continues the same race")
	var shot := OS.get_environment("JJANG_RACE_SCREENSHOT")
	if not shot.is_empty():
		step(150)
		for _frame in 35:
			await process_frame
		await RenderingServer.frame_post_draw
		var frame := root.get_texture().get_image()
		need(frame != null and frame.save_png(shot) == OK, "renders actual racing HUD and original track")
	for _i in 4000:
		step(1)
		if race.page == Racing.Page.FINISH:
			break
	var records: Dictionary = game.save_data.get("racing_records", {})
	need(race.page == Racing.Page.FINISH and race.best and records.has("bg_circurt01:1"), "full race completes and records best per circuit and laps")
	var disk: Variant = JSON.parse_string(FileAccess.get_file_as_string(save))
	need(disk is Dictionary and disk.get("current_map") == "bg_jjangpu" and Racing.Legacy.vec(disk.get("player_pos")) == Vector2(850, 2310), "time trial saves the safe town return bookmark")
	need(not game.store_race_record({"map_id":"bg_circurt01","laps":1,"time_sec":300.0}), "slower time does not overwrite best")
	race.rows[0].pressed.emit()
	need(race.page == Racing.Page.MAIN and game.output.visible, "race result can return to menu without leaving the field")
	race.rows[2].pressed.emit()
	need(race.page == Racing.Page.RECORDS and race.entries.size() == 2, "records menu reads saved best")
	pad(JOY_BUTTON_A)
	start_solo(race, 1)
	need(race.session.course == "bg_circurt02" and str(game.player.actor_id) == skin, "second circuit works without changing story player")
	pad(JOY_BUTTON_START)
	race.rows[1].pressed.emit()
	need(game.vm.top_id == "ev_racing_exit" and race.closing, "quit confirmation opens original exit")
	step(1)
	need(game.ui.fade.color.a < 0.05 and game.racing == race, "outgoing fade starts on circuit")
	step(17)
	need(game.racing == race and game.ui.fade.color.a > 0.65, "circuit stays until the authored wait ends")
	step(2)
	need(game.racing == null and game.map_id == "bg_jjangpu" and game.ui.fade.color.a < 0.90, "town swap overlaps original 0.4s fade at authored 0.3s")
	step(32)
	need(game.ui.fade.color.a > 0.60 and game.ui.overlay_active("progress_1"), "progress text restores during original incoming fade")
	step(25)
	exit_racing()
	need(game.ui.fade.color.a < 0.001, "return fade clears naturally")
	need(game.racing == null and game.map_id == "bg_jjangpu" and game.player.position == Vector2(850,2310) and game.player.visible and game.output.visible, "original exit restores town and renderer")
	need(game.actor_list("dani_k")[0].visible and game.actor_list("dani_k")[0].following == game.player, "followers restored without save changes")
	need(game.save_data.get("racing_records", {}).size() == 1, "abandoned race does not add a record")
	await run_competition()
	print("RACING_SMOKE checks=", checks, " failures=", failures)
	game.queue_free()
	await process_frame
	await process_frame
	quit(0 if failures.is_empty() else 1)

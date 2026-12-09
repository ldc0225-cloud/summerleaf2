extends SceneTree

const Game := preload("res://game.tscn")
const Ball := preload("res://runtime/baseball.gd")
const Rules := preload("res://runtime/baseball_rules.gd")
const Legacy := preload("res://runtime/legacy_data.gd")
var game
var checks := 0
var failures: Array[String] = []

func _initialize() -> void:
	call_deferred("run")

func need(ok: bool, title: String) -> bool:
	checks += 1
	if not ok:
		failures.append(title)
		push_error(title)
	return ok

func step(n: int) -> void:
	for _i in n:
		game._physics_process(1.0 / 60.0)

func press(pointer: bool) -> void:
	if pointer:
		var touch := InputEventMouseButton.new()
		touch.button_index = MOUSE_BUTTON_LEFT
		touch.pressed = true
		touch.position = Vector2(160,120)
		game._unhandled_input(touch)
	else:
		var button := InputEventJoypadButton.new()
		button.button_index = JOY_BUTTON_A
		button.pressed = true
		game._unhandled_input(button)

func begin(yes: bool) -> void:
	game.player.position = Vector2(880,2300)
	game.prior_zones.clear()
	game.action()
	for _i in 1100:
		if game.vm.prompt == "choice":
			game.vm.confirm(yes)
		elif game.vm.prompt == "talk":
			game.vm.confirm()
		step(1)
		if not yes and not game.vm.active():
			break
		if is_instance_valid(game.baseball) and not game.vm.active():
			break

func finish() -> void:
	for _i in 650:
		step(1)
		if not game.vm.active() and not is_instance_valid(game.baseball):
			break


func pad(code: JoyButton) -> void:
	var event := InputEventJoypadButton.new()
	event.button_index = code
	event.pressed = true
	game._unhandled_input(event)

func select_entry(i: int) -> void:
	game.ui.baseball_choices[i].pressed.emit()

func run_versus(b: Ball, mode: Ball.Mode) -> void:
	select_entry(1 if mode in [Ball.Mode.DUO_ALT, Ball.Mode.DUO_BATCH] else 0)
	need(b.menu == (Ball.Menu.SOLO if mode == Ball.Mode.NPC else Ball.Menu.DUO), "menu opens the original mode group")
	select_entry(0 if mode == Ball.Mode.DUO_ALT else 1)
	need(b.menu == Ball.Menu.PICK_FIRST, "mode opens first batter selection")
	select_entry(0)
	need(b.menu == Ball.Menu.PICK_SECOND and not b._pick_roster().has(b.first_char), "opponent cannot pick the first batter")
	select_entry(0)
	need(b.state == Ball.State.AIM and b.mode == mode and b.first_char != b.second_char, "selected characters open first plate appearance")
	need(str(game.player.actor_id) != "" and not game.player.visual.visible and not b.batter_art.is_empty(), "batter art is separate from saved player")
	for i in 10:
		need(b.batting_second == (i >= 5 if mode == Ball.Mode.DUO_BATCH else i % 2 == 1), "each side bats in original order")
		if mode == Ball.Mode.NPC and b.batting_second:
			need(b.state != Ball.State.AIM and not b.plan.is_empty(), "NPC chooses a shot without input")
		else:
			b.angle = 0.0
			press(false)
			b.marker = 0.50 if b.batting_second else (0.22 if i % 2 == 0 else 0.50)
			press(true)
		for _frame in 720:
			step(1)
			if b.state == Ball.State.RESULT:
				break
		if not need(b.state == Ball.State.RESULT, "each turn resolves an actual shot"):
			return
		press(false)
	need(b.state == Ball.State.MATCH_END and b.carries.size() == 5 and b.second_carries.size() == 5, "both sides finish five shots")
	var first_m := b.rules.top_three_meters(b.carries)
	var second_m := b.rules.top_three_meters(b.second_carries)
	if mode == Ball.Mode.DUO_BATCH:
		var expected := Rules.batch_winner(b.homers, first_m, b.second_homers, second_m)
		need(b.winner == expected, "batch mode uses homers before distance")
	else:
		var expected := Vector2i.ZERO
		for i in 5:
			var compare := Rules.compare_scores(b.carries[i], b.second_carries[i])
			expected += Vector2i(int(compare > 0), int(compare < 0))
		var bonus := Rules.compare_scores(first_m, second_m)
		expected += Vector2i(int(bonus > 0), int(bonus < 0))
		need(b.points == expected and b.winner == Rules.compare_scores(expected.x, expected.y), "alternate mode awards one point per round plus distance bonus")
	need(game.ui.baseball_scores.visible and game.save_data.get("baseball_records", []).size() == 1, "versus result is shown without adding a solo record")
	press(false)
	need(b.state == Ball.State.MENU and b.menu == Ball.Menu.MAIN, "result returns to the original main menu")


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
	game.vm.abort()
	game.ui.set_fade(0.0, 0.0)
	game.session["gamestart"] = 2
	game.session["field_boot_ready"] = 1
	game.save_data["mainprogress"] = "010200"
	game.save_data["baseball_difficulty"] = "normal"
	game.save_data["progress_flower1_1"] = 1009
	game.load_map("bg_jjangpu", Vector2(880,2300))
	game.place({"target":"dani_k","pos":[862,2300]})
	game.follow({"follower":"dani_k","leader":"player"},true)
	begin(false)
	need(game.map_id == "bg_jjangpu" and game.baseball == null, "decline remains in town")
	begin(true)
	if not need(game.map_id == "bg_baseball1" and is_instance_valid(game.baseball), "original town entry and stadium trigger start the activity"):
		quit(1)
		return
	var b: Ball = game.baseball
	need(b.state == Ball.State.MENU and game.ui.baseball_exit.visible, "original stadium offers solo record")
	need(not game.actor_list("dani_k")[0].visible and not game.write_save(), "party hidden and no stadium coordinates saved")
	need(not b.bat_idle.is_empty() and not b.bat_swing.is_empty(), "uses original bat overlay art")
	b.rng.seed = 11
	press(false)
	press(false)
	press(false)
	step(8)
	need(b.state == Ball.State.AIM and absf(b.angle) <= 22.0, "D-pad A starts moving direction gauge")
	var kinds := [0.61, 0.50, 0.56, 0.22, 0.50]
	var record := []
	var traveled := false
	for i in kinds.size():
		# Stabilize the sweeping markers; controller/pointer still lock them via real input.
		b.angle = 0.0
		press(i % 2 == 0)
		var batted: bool = b.state == Ball.State.POWER and game.camera_target.is_empty()
		step(1)
		need(batted and game.ui.baseball_bar.visible, "second gauge opens and is rendered")
		if i == 0:
			var shot := OS.get_environment("JJANG_BASEBALL_SCREENSHOT")
			if not shot.is_empty():
				for _i in 110:
					await process_frame
				await RenderingServer.frame_post_draw
				var frame := root.get_texture().get_image()
				need(frame != null and frame.save_png(shot) == OK, "rendered original stadium and power gauge")
		b.marker = float(kinds[i])
		press(i % 2 != 0)
		for _frame in 650:
			step(1)
			traveled = traveled or (b.state == Ball.State.ARC and b.ball_h > 30)
			if b.state == Ball.State.RESULT:
				break
		need(b.state == Ball.State.RESULT and b.carries.size() == i + 1, "each swing flies and scores once")
		if i == 0:
			need(b.last["is_foul"] and b.last["meters"] == 0, "bad timing gives a zero-point foul")
		record.append(float(b.last["carry_px"]))
		press(false)
	need(traveled, "camera tracks a raised fly ball")
	need(b.state == Ball.State.RECORD and b.finished_record and record.size() == 5 and game.ui.baseball_scores.visible, "five swings reach record screen")
	var table: Array = game.save_data.get("baseball_records", [])
	need(table.size() == 1 and table[0]["score"] == Rules.nearest_even(b.rules.top_three_meters(record)) and table[0]["score"] > 0, "record scores best three balls")
	var saved: Variant = JSON.parse_string(FileAccess.get_file_as_string(save))
	need(saved is Dictionary and saved.get("current_map") == "bg_jjangpu" and saved.get("baseball_records", []).size() == 1, "record writes a safe return bookmark")
	press(false)
	game.ui.baseball_exit.pressed.emit()
	finish()
	need(game.baseball == null and game.map_id == "bg_jjangpu" and game.player.position == Vector2(853,2304), "authored exit restores town")
	need(game.actor_list("dani_k")[0].visible and game.actor_list("dani_k")[0].following == game.player, "party restores without changing roster")
	begin(true)
	b = game.baseball
	var original_player := str(game.player.actor_id)
	pad(JOY_BUTTON_DPAD_DOWN)
	pad(JOY_BUTTON_DPAD_DOWN)
	press(false)
	need(b.menu == Ball.Menu.RECORDS and game.ui.baseball_scores.text.contains("1."), "records menu shows saved rank")
	press(true)
	pad(JOY_BUTTON_DPAD_DOWN)
	pad(JOY_BUTTON_DPAD_DOWN)
	pad(JOY_BUTTON_DPAD_DOWN)
	press(false)
	need(b.menu == Ball.Menu.DIFFICULTY, "controller can reach difficulty")
	select_entry(2)
	need(b.rules.diff_prefix == "difficulty_hard_" and game.save_data.get("baseball_difficulty") == "hard", "difficulty applies original balance")
	var diff_save: Variant = JSON.parse_string(FileAccess.get_file_as_string(save))
	need(diff_save is Dictionary and diff_save.get("baseball_difficulty") == "hard" and diff_save.get("current_map") == "bg_jjangpu", "difficulty persists at safe return map")
	b.rng.seed = 610
	run_versus(b, Ball.Mode.NPC)
	run_versus(b, Ball.Mode.DUO_ALT)
	run_versus(b, Ball.Mode.DUO_BATCH)
	need(str(game.player.actor_id) == original_player, "versus games never change the player's story identity")
	game.ui.baseball_exit.pressed.emit()
	finish()
	need(game.baseball == null and game.save_data.get("baseball_records", []).size() == 1, "cancel does not add a record")
	print("BASEBALL_SMOKE checks=", checks, " failures=", failures)
	game.queue_free()
	await process_frame
	await process_frame
	quit(0 if failures.is_empty() else 1)

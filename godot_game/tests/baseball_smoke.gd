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
	finish()
	need(game.baseball == null and game.map_id == "bg_jjangpu" and game.player.position == Vector2(853,2304), "authored exit restores town")
	need(game.actor_list("dani_k")[0].visible and game.actor_list("dani_k")[0].following == game.player, "party restores without changing roster")
	begin(true)
	game.ui.baseball_exit.pressed.emit()
	finish()
	need(game.baseball == null and game.save_data.get("baseball_records", []).size() == 1, "cancel does not add a record")
	print("BASEBALL_SMOKE checks=", checks, " failures=", failures)
	game.queue_free()
	await process_frame
	await process_frame
	quit(0 if failures.is_empty() else 1)

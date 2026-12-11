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
	need(b.state == Ball.State.INTRO and b.tour_points.size() == 4, "authored stadium camera tour plays")
	press(false)
	need(b.state == Ball.State.AIM and b.mode == mode and b.first_char != b.second_char, "selected characters open first plate appearance")
	need(str(game.player.actor_id) != "" and not game.player.visual.visible and not b.batter_art.is_empty(), "batter art is separate from saved player")
	for i in 10:
		if b.state == Ball.State.TURN_FADE:
			step(45)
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
	step(1)
	need(game.ui.baseball_hud.panel == "final" and game.save_data.get("baseball_records", []).size() == 1,
		"two-sided versus result is shown without adding a solo record")
	var out := OS.get_environment("JJANG_BASEBALL_HUD_SHOTS")
	if not out.is_empty() and mode == Ball.Mode.DUO_ALT:
		await process_frame
		await RenderingServer.frame_post_draw
		var frame := root.get_texture().get_image()
		need(game.ui.baseball_hud.portraits.size() == 2 and not game.ui.baseball_hud.portraits[0]["frames"].is_empty(),
			"original batter art is animated on both sides of the result")
		need(frame != null and frame.save_png(out.path_join("baseball-final.png")) == OK, "renders the two-sided final result")
	press(false)
	need(b.state == Ball.State.MENU and b.menu == Ball.Menu.MAIN, "result returns to the original main menu")



func authored_mode(mode: String, at := Vector2(720, 2280)) -> Ball:
	return game.baseball if game._start_baseball({"map":"bg_baseball1", "mode":mode, "return_map":"bg_jjangpu", "return_pos":[at.x, at.y]}) else null

func play_fast_hits(b: Ball, marker: float) -> void:
	if b.state == Ball.State.INTRO:
		press(false)
	for _i in 5:
		if not need(b.state == Ball.State.AIM, "single-player timed mode opens batting gauge"):
			return
		b.angle = 0.0
		press(false)
		b.marker = marker
		press(true)
		for _frame in 720:
			step(1)
			if b.state == Ball.State.RESULT:
				break
		if not need(b.state == Ball.State.RESULT, "single-player shot completes"):
			return
		press(false)

func test_fielding(b: Ball) -> void:
	need(b.fielders.size() == 5 and not b.fielders.has(game.actor_list("dani_k")[0]), "five original outfielders, no followers")
	var fielder = b.fielders.keys()[0]
	var home: Vector2 = b.fielders[fielder]
	b.aim()
	b.plan = {"kind": Rules.Swing.NORMAL, "is_foul": false, "is_home_run": false, "fence_hit": false, "land_xy": home,
		"seconds": 1.0 / 60.0, "peak": 10.0, "carry_px": 200.0, "ground_angle_deg": 0.0}
	b._ground_setup()
	b.ball_at = home + Vector2(38, 0)
	b.ball_h = 2.0
	b.enter(Ball.State.ARC)
	need(not b._tick_fielders(1.0) and b.chasers.has(fielder), "fielder pursues but cannot catch a ball in its arc")
	need(not fielder.path.is_empty(), "nearby original fielder actually moves toward the ball")
	step(1)
	b.ball_at = home
	b.ball_h = 12.0
	need(not b._tick_fielders(1.0), "fielder cannot catch a high bounce")
	b.ball_h = 1.0
	need(b._tick_fielders(1.0) and b.state == Ball.State.CATCH and b.catcher == fielder, "nearby fielder catches a low ball")
	step(32)
	need(b.state == Ball.State.RESULT and b.last.get("meters", 0.0) > 0, "catch does not erase the hit distance")
	b.aim()
	need(b.catcher == null and fielder.position == home and fielder.path.is_empty(), "next hit restores fielders and releases ball")
	b.plan = {"kind": Rules.Swing.NORMAL, "is_foul": false, "is_home_run": false, "fence_hit": false, "land_xy": home}
	b.ball_at = home
	b.first_landing = home
	b.ground_from = home
	b.ground_rebounded = false
	b.ground_dir = Vector2.LEFT
	var outside := Vector2(-10.0, home.y)
	need(b._try_ground_boundary(outside, home.distance_to(outside)) and b.ground_rebounded and b.ground_dir == Vector2.RIGHT,
		"ground contact reverses the ball instead of ending the play at first contact")
	need(b.first_landing == home and b.plan["land_xy"] == home, "fence rebound never overwrites the first touchdown")

func test_story_and_demo() -> void:
	var b := authored_mode("story")
	if not need(is_instance_valid(b) and b.mode == Ball.Mode.STORY and b.state == Ball.State.INTRO, "authored story starts directly"):
		return
	b.rules.field["difficulty_hard_npc_band_weights"] = [1, 0, 0, 0, 0, 0]
	b.rng.seed = 71
	play_fast_hits(b, 0.50)
	need(b.state == Ball.State.NPC_SUMMARY and b.second_carries.size() == 5, "story runs five NPC shots and reveals them")
	step(190)
	need(b.state == Ball.State.MATCH_END and b.winner == 1 and game.save_data.get("progress_baseball_story") == 1 and game.save_data.get("progress_baseball_seed") == 1, "story win grants original flags")
	game.finish_baseball()
	finish()
	need(game.map_id == "bg_jjangpu" and game.player.position == Vector2(720, 2280), "explicit story return is preserved")
	game.save_data.erase("progress_baseball_story")
	game.save_data.erase("progress_baseball_seed")
	b = authored_mode("story")
	if not need(is_instance_valid(b), "story can be played again"):
		return
	b.rules.field["difficulty_hard_npc_band_weights"] = [0, 0, 0, 0, 0, 1]
	b.rng.seed = 71
	play_fast_hits(b, 0.585)
	step(190)
	need(b.state == Ball.State.MATCH_END and b.winner == -1 and not game.save_data.has("progress_baseball_seed"), "story loss does not grant the seed")
	game.finish_baseball()
	finish()
	b = authored_mode("demo", Vector2(715, 2280))
	if not need(is_instance_valid(b) and b.mode == Ball.Mode.DEMO and b.menu == Ball.Menu.PICK_FIRST, "demo opens character selection"):
		return
	select_entry(0)
	play_fast_hits(b, 0.50)
	step(1)
	need(b.state == Ball.State.DEMO_END and game.ui.baseball_hud.panel == "final" and not b.match_lines.is_empty(),
		"demo presents all five hits")
	press(false)
	need(b.menu == Ball.Menu.DEMO_REPLAY, "demo asks to replay")
	select_entry(0)
	need(b.menu == Ball.Menu.PICK_FIRST, "replay returns to demo character selection")
	select_entry(b.menu_entries().size() - 1)
	finish()
	need(game.baseball == null and game.player.position == Vector2(715, 2280) and game.save_data.get("baseball_records", []).size() == 1,
		"demo leaves via its own return point and does not save a record")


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
	need(b.scoreboards.size() == 1 and not game.ui.baseball_world_board.visible, "the original stadium board is located and stays hidden in the menu")
	var board_model: Dictionary = b.scoreboards[0]
	var board_actor: Variant = board_model["actor"]
	need(board_actor.position == Vector2(320, 176) and game.ui.baseball_world_board.metrics(board_actor.authored, board_model["style"], board_actor.visual.texture) == Vector2(128, 72),
		"scoreboard uses the authored foot location, eightfold size, and fallback plate")
	need(not game.actor_list("dani_k")[0].visible and not game.write_save(), "party hidden and no stadium coordinates saved")
	need(not b.bat_idle.is_empty() and not b.bat_swing.is_empty(), "uses original bat overlay art")
	b.rng.seed = 11
	press(false)
	press(false)
	press(false)
	press(false)
	step(8)
	need(b.state == Ball.State.AIM and absf(b.angle) <= 22.0, "D-pad A starts moving direction gauge")
	need(game.ui.baseball_hud.panel == "aim" and game.ui.baseball_hud.timer_left() > 4.0,
		"original fan guide and remaining time are tied to the active aim phase")
	need(game.ui.baseball_world_board.visible and not game.ui.baseball_board.visible and b.scoreboard_lines()[0] == "세트 0/5",
		"actual stadium board replaces the detached HUD and shows the original set count")
	var board_shot := OS.get_environment("JJANG_BASEBALL_BOARD_SCREENSHOT")
	if not board_shot.is_empty():
		var pivot: Vector2 = game.camera_fixed
		var damping: float = game.camera_damping
		game.camera_fixed = board_actor.position + Vector2(0, -42)
		game.camera_damping = 0.0
		game._update_camera(1.0 / 60.0)
		game.ui.render_state(1.0 / 60.0)
		game.ui.set_fade(0.0, 0.0)
		for _i in 8:
			await process_frame
		await RenderingServer.frame_post_draw
		var picture := root.get_texture().get_image()
		need(picture != null and picture.save_png(board_shot) == OK, "original green scoreboard draws at its stadium location")
		game.camera_fixed = pivot
		game.camera_damping = damping
		game._update_camera(1.0 / 60.0)
	need(b.ball_at == Vector2(166, 422) and is_equal_approx(b.ball_h, 16.0),
		"rendered ball starts on the placed ball1 tee")
	var flight_shots := OS.get_environment("JJANG_BASEBALL_FLIGHT_SHOTS")
	step(15)
	need(is_equal_approx(game.tilt, b.rules.num("tilt_compressed", 0.68)) and game.tilt < 0.4,
		"stadium compresses to the authored 0.30 at aim")
	if not flight_shots.is_empty():
		for _i in 100:
			await process_frame
		await RenderingServer.frame_post_draw
		need(root.get_texture().get_image().save_png(flight_shots.path_join("baseball-aim.png")) == OK, "captures the tilted stadium")
	var kinds := [0.61, 0.50, 0.56, 0.22, 0.50]
	var record := []
	var traveled := false
	for i in kinds.size():
		# Stabilize the sweeping markers; controller/pointer still lock them via real input.
		b.angle = 0.0
		press(i % 2 == 0)
		var batted: bool = b.state == Ball.State.POWER and game.camera_target.is_empty()
		step(1)
		need(batted and game.ui.baseball_hud.panel == "power", "second gauge opens and is rendered")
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
		var saw_swing := false
		var saw_peak := false
		var captured_flight := false
		for _frame in 650:
			step(1)
			if not saw_swing and b.state == Ball.State.SWING:
				var kind: int = b.plan["kind"]
				saw_swing = true
				need(is_equal_approx(game.tilt_goal, 1.0) and not game.ambient.settings.has("shake") and
					(kind != Rules.Swing.POWER or is_equal_approx(game.zoom, b.rules.num("power_swing_zoom_value", 4.0))),
					"all swings start flattening the stadium and power zoom precedes impact")
			if not saw_peak and b.state == Ball.State.ARC and b.elapsed >= 0.5 * float(b.plan["seconds"]):
				saw_peak = true
				var u := b.elapsed / float(b.plan["seconds"])
				var expected := 4.0 * float(b.plan["peak"]) * u * (1.0 - u) + b.rules.tee_height * (1.0 - u)
				var shadow: Vector2 = game._world_to_hud(b.ball_at)
				var ball: Vector2 = game._world_to_hud(b.ball_at - Vector2(0, b.ball_h))
				need(is_equal_approx(game.tilt, 1.0) and shadow.is_equal_approx(game._world_to_hud(game.camera_fixed)) and
					absf((shadow.y - ball.y) - expected) < 0.1,
					"flattened 2× camera follows the ground and shows the full original parabolic height")
			# The strongest hits can leave the frame at the apex. Capture
			# the rising phase once both the ball and its shadow fit.
			if not flight_shots.is_empty() and i == 1 and not captured_flight and b.state == Ball.State.ARC and b.ball_h >= 85.0:
				captured_flight = true
				await process_frame
				await RenderingServer.frame_post_draw
				need(root.get_texture().get_image().save_png(flight_shots.path_join("baseball-flight.png")) == OK, "captures the fly-ball arc")
			if b.state == Ball.State.ARC and b.elapsed < 0.001 and b.plan["kind"] == Rules.Swing.POWER:
				need(game.ambient.settings.has("shake") and is_equal_approx(game.zoom_target, b.rules.num("intro_zoom_play", 2.0)),
					"power contact restores play zoom and begins screen shake")
			traveled = traveled or (b.state == Ball.State.ARC and b.ball_h > 30)
			if b.state == Ball.State.RESULT:
				break
		need(b.state == Ball.State.RESULT and b.carries.size() == i + 1 and saw_swing and saw_peak and
			not game.ambient.settings.has("shake"), "each swing flies, stops shaking and scores once")
		if i == 0:
			need(game.ui.baseball_hud.panel == "hit" and game.ui.baseball_hud.hides_footer(),
				"original result announcement replaces the ordinary caption")
			var result_dir := OS.get_environment("JJANG_BASEBALL_HUD_SHOTS")
			if not result_dir.is_empty():
				await process_frame
				await RenderingServer.frame_post_draw
				need(root.get_texture().get_image().save_png(result_dir.path_join("baseball-hit.png")) == OK,
					"renders the hit announcement")
			need(b.last["is_foul"] and b.last["meters"] == 0, "bad timing gives a zero-point foul")
		record.append(float(b.last["carry_px"]))
		press(false)
	need(traveled, "camera tracks a raised fly ball")
	step(1)
	need(b.state == Ball.State.RECORD and b.finished_record and record.size() == 5 and game.ui.baseball_hud.panel == "ranks",
		"five swings reach the original ranked record screen")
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
	step(1)
	need(b.menu == Ball.Menu.RECORDS and game.ui.baseball_hud.panel == "ranks" and game.save_data["baseball_records"].size() == 1,
		"records menu shows saved rank")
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
	await run_versus(b, Ball.Mode.NPC)
	await run_versus(b, Ball.Mode.DUO_ALT)
	await run_versus(b, Ball.Mode.DUO_BATCH)
	need(str(game.player.actor_id) == original_player, "versus games never change the player's story identity")
	test_fielding(b)
	game.ui.baseball_exit.pressed.emit()
	finish()
	need(game.baseball == null and game.save_data.get("baseball_records", []).size() == 1, "cancel does not add a record")
	test_story_and_demo()
	print("BASEBALL_SMOKE checks=", checks, " failures=", failures)
	game.queue_free()
	await process_frame
	await process_frame
	quit(0 if failures.is_empty() else 1)

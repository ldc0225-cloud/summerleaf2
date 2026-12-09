extends SceneTree

const GameScene := preload("res://game.tscn")
const Arena := preload("res://runtime/bullfrog_arena.gd")
const Battle := preload("res://runtime/bullfrog_battle.gd")
const P := Battle.Phase
var game
var checks := 0
var failures: Array[String] = []
var dt := 1.0 / 60.0
var presentation := {}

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
		game._physics_process(dt)

func begin(id: String) -> bool:
	if not need(game.vm.start(id), "authored entry event starts: " + id):
		return false
	for _i in 900:
		step(1)
		if is_instance_valid(game.bullfrog) and not game.vm.active():
			return true
	need(false, "authored entry reaches battle: " + id)
	return false

func route(from: Vector2i, destinations: Array, a: Arena) -> Vector2i:
	if from in destinations:
		return Arena.INVALID_TILE
	var queue: Array[Vector2i] = [from]
	var first := {from: Arena.INVALID_TILE}
	while not queue.is_empty():
		var at: Vector2i = queue.pop_front()
		for d: Vector2i in Arena.CARDINAL:
			var next := at + d
			if first.has(next) or not a.can_jump(at, next):
				continue
			first[next] = next if at == from else first[at]
			if next in destinations:
				return first[next]
			queue.append(next)
	return Arena.INVALID_TILE

func drive(b: Battle, mode: String) -> void:
	if not b.moving_allowed():
		return
	var candidates: Array = []
	if b.phase == P.WAVES and b.settled < b.waves.size():
		candidates = b.waves[b.settled].danger if mode == "lose" else b.waves[b.settled].safe
	elif mode == "win" and b.phase in [P.ALLY_READY, P.COUNTER] and b.ally != Arena.INVALID_TILE:
		candidates = [b.ally]
	if not candidates.is_empty():
		var next := route(b.tile, candidates, b.arena)
		if next != Arena.INVALID_TILE:
			game.bullfrog.jump_to(next)

func take_frame(path: String) -> bool:
	# Replay ticks deliberately skip real-time Tween updates. Keep the entry fade
	# out of the phase capture while retaining the battle water tint.
	game.ui.set_fade(0.0, 0.0)
	for _i in 12:
		await process_frame
	await RenderingServer.frame_post_draw
	var frame := root.get_texture().get_image()
	return frame != null and frame.save_png(path) == OK

func play(mode: String) -> Dictionary:
	var b: Battle = game.bullfrog.battle
	b.rng.seed = 9417
	var visited := {}
	var counter_shot := OS.get_environment("JJANG_BULLFROG_COUNTER_SCREENSHOT") if mode == "win" else ""
	var splash_shot := OS.get_environment("JJANG_BULLFROG_SPLASH_SCREENSHOT") if mode == "win" else ""
	for _i in 30500:
		visited[b.phase] = true
		drive(b, mode)
		step(1)
		if is_instance_valid(game.bullfrog):
			var view = game.bullfrog
			if b.phase == P.PREP and is_equal_approx(game.zoom, b.sec("counter_zoom_value")):
				presentation["zoom"] = game.camera_fixed == b.arena.center(b.tile) and is_equal_approx(game.tilt, b.sec("boss_jump_tilt_factor"))
				if not counter_shot.is_empty() and presentation["zoom"]:
					need(await take_frame(counter_shot), "rendered counter at its authored zoom and tilt")
					counter_shot = ""
			if b.phase == P.ASCENT and is_equal_approx(game.zoom, b.sec("arena_world_zoom")):
				presentation["restore"] = game.camera_fixed == b.arena.camera_center
			if b.phase == P.SPLASH and view.splash_screen.visible and view.splash_screen.color.a > 0.8:
				presentation["splash"] = view.splash_screen.color.b8 == 255 and not view.splashes.is_empty()
			if b.phase == P.SPLASH and not splash_shot.is_empty() and view.splash_screen.color.a > 0.36:
				need(await take_frame(splash_shot), "rendered splash with blue water tint")
				splash_shot = ""
			if b.phase == P.SINK and not view.splashes.is_empty():
				presentation["counter_splash"] = not view.splash_screen.visible
		if game.vm.top_id == "ev_bullfrog_exit" and game.vm.active():
			break
	return visited

func finish_exit(accept: bool) -> void:
	for _i in 5500:
		if not game.vm.active():
			return
		if game.vm.prompt == "choice" and not accept:
			game.ui.no.pressed.emit()
		elif game.vm.prompt in ["talk", "auto", "choice"]:
			game.ui.yes.pressed.emit()
		step(1)
	need(false, "authored exit and its nested story resolve")

func setup_field(map_id: String, pos: Vector2) -> void:
	game.load_map(map_id, pos)
	game.session["gamestart"] = 2
	game.session["field_boot_ready"] = 1
	game.save_data["mainprogress"] = "010200"
	game.save_data["progress_flower1_1"] = 1009

func reopen_field() -> void:
	game.queue_free()
	await process_frame
	game = GameScene.instantiate()
	root.add_child(game)
	game.set_physics_process(false)
	game.smoke_mode = false # Use production save cadence with the isolated test filename.
	# Skip the logo/demo portion, then take the real Continue branch.
	game.vm.abort()
	game.vm.abort()
	finish_exit(true)

func press_contact(at: Vector2, id: String) -> bool:
	game.player.position = at
	game.player.previous = at
	game.player.clear_motion()
	step(1)
	return need(game.vm.active() and game.vm.top_id == id, "authored player contact reaches " + id)

func cleanup() -> void:
	print("BULLFROG_SMOKE checks=", checks, " failures=", failures)
	game.queue_free()
	await process_frame
	await process_frame
	quit(0 if failures.is_empty() else 1)

func run() -> void:
	var save := OS.get_environment("JJANG_GODOT_TEST_SAVE")
	if save.is_empty() or not save.get_file().begins_with("jjang-smoke-"):
		quit(3)
		return
	game = GameScene.instantiate()
	root.add_child(game)
	game.set_physics_process(false)
	game.smoke_mode = false # Use production save cadence with the isolated test filename.
	game.startup_phase = 2
	game.vm.abort()
	setup_field("bg_jjangpu", Vector2(1232, 2304))
	game.place({"target": "dani_k", "pos": [1230, 2300]})
	game.follow({"follower": "dani_k", "leader": "player"}, true)
	if not begin("ev_bullfrog_enter"):
		await cleanup()
		return
	var b: Battle = game.bullfrog.battle
	need(game.map_id == "bg_pond01" and game.ui.bullfrog_exit.visible and not game.player.visible, "arena and intro appear, field movement is suspended")
	need(not game.write_save(), "cannot save temporary arena coordinates")
	var party: Array = game.actor_list("dani_k")
	need(party.size() == 1 and not party[0].visible, "same party is hidden without changing membership")
	step(360)
	need(b.phase in [P.TITLE, P.WAIT] and game.player.visible and game.camera_fixed == Vector2(160, 360), "camera pan completes and player enters")
	need(game.bullfrog.land.size() == 3 and not game.bullfrog.drop_art.is_empty() and not game.bullfrog.boss_art["idle"].is_empty(), "original leaf, water and boss art loaded")
	need(not game.bullfrog.wave_art.is_empty() and not game.bullfrog.counter_splash_art.is_empty(), "independent landing ripple and counter splash art are loaded")
	var right := InputEventKey.new()
	right.physical_keycode = KEY_RIGHT
	right.pressed = true
	game._unhandled_input(right)
	step(30)
	need(b.tile == Vector2i(1, 6), "keyboard jumps one leaf with a landing arc")
	need(game.bullfrog.leaf_hits.has(b.tile) and not game.player.shadow.visible, "ripple shares leaf landing trigger and ordinary shadow is suppressed")
	var warning := {"shadow_at": 0.0, "drop_at": 1.0}
	var alpha_mid: float = game.bullfrog._warning_alpha(warning, 0.5)
	var alpha_end: float = game.bullfrog._warning_alpha(warning, 0.97)
	need(alpha_mid > alpha_end and alpha_end > 0 and game.bullfrog._warning_alpha(warning, 1.0) == 0.0,
		"warning shadows pulse, fade at both edges and vanish before descent")
	var pointer := InputEventMouseButton.new()
	pointer.button_index = MOUSE_BUTTON_LEFT
	pointer.pressed = true
	pointer.position = Vector2(112, 224)
	game._unhandled_input(pointer)
	step(30)
	need(b.tile == Vector2i(2, 6), "pointer uses exact arena coordinates")
	var dpad := InputEventJoypadButton.new()
	dpad.button_index = JOY_BUTTON_DPAD_UP
	dpad.pressed = true
	game._unhandled_input(dpad)
	step(30)
	need(b.tile == Vector2i(2, 5), "handheld D-pad jumps vertically")
	var shot := OS.get_environment("JJANG_BULLFROG_SCREENSHOT")
	if not shot.is_empty():
		for _i in 65:
			await process_frame
		await RenderingServer.frame_post_draw
		var frame := root.get_texture().get_image()
		need(frame != null and frame.save_png(shot) == OK, "rendered arena picture")
	game.ui.bullfrog_exit.pressed.emit()
	finish_exit(true)
	need(not is_instance_valid(game.bullfrog) and game.map_id == "bg_jjangpu" and game.player.position.distance_to(Vector2(816,2304)) < 1, "manual exit uses the original return location")
	need(game.save_data.get("progress_bullfrog_win") == 0 and not game.ui.bullfrog_exit.visible, "quit awards no result and clears the activity UI")
	party = game.actor_list("dani_k")
	need(party.size() == 1 and party[0].visible and party[0].following == game.player, "return restores the same party")

	setup_field("bg_pond02", Vector2(768,416))
	if not begin("ev_flower1_5_5_3"):
		await cleanup()
		return
	var won := await play("win")
	need(won.has(P.WAVES) and won.has(P.PREP) and won.has(P.TICKLE) and won.has(P.WIN), "move through the real waves, all counters and victory")
	need(presentation.get("zoom", false) and presentation.get("restore", false), "counter prep zooms to player's leaf with authored tilt and restores arena on ascent")
	need(presentation.get("splash", false) and presentation.get("counter_splash", false), "attack splashes fade blue, counter splashes animate without tint")
	need(game.save_data.get("progress_bullfrog_win") == 1 and game.save_data.get("progress_frog_minigame_win") == 1, "win stores both original victory flags")
	var saved: Variant = JSON.parse_string(FileAccess.get_file_as_string(save))
	need(saved is Dictionary and saved.get("current_map") != "bg_pond01" and saved.get("progress_bullfrog_win") == 1, "winning bookmark is saved outside the arena")
	finish_exit(true)
	need(not game.vm.active() and game.map_id == "bg_pond00" and game.session.get("progress_flower1_1") == 1007, "original win dialogue returns to the story after the battle")
	need(game.saved_disk.has("bullfrog_unplanted_seed") and not game.saved_disk.has("bullfrog_pending_return"), "completed victory saves only the unplanted seed handoff")
	await reopen_field()
	need(game.map_id == "bg_pond00" and game.lookup("progress_flower1_1") == 1007, "continuing retains the seed between battle and chapter outro")
	if press_contact(Vector2(8, 62), "ev_gotothejjangpu3"):
		finish_exit(true)
		need(game.map_id == "bg_jjangpu" and game.lookup("progress_flower1_1") == 1008 and not game.saved_disk.has("bullfrog_unplanted_seed"), "real return door completes the chapter and clears the seed handoff")

	setup_field("bg_pond02", Vector2(768,416))
	if not begin("ev_flower1_5_5_3"):
		await cleanup()
		return
	var lost := await play("lose")
	need(lost.has(P.LOSE) and game.save_data.get("progress_bullfrog_win") == 2, "repeated failed dodges play the defeat ending")
	finish_exit(true)
	need(not game.vm.active() and game.map_id == "bg_pond02" and game.save_data.get("progress_flower1_1") == 1008, "authored defeat offers a rematch")

	if press_contact(Vector2(744, 412), "ev_flower1_5_5_1"):
		finish_exit(true)
		need(is_instance_valid(game.bullfrog) and game.map_id == "bg_pond01", "same pond triggers the authored rematch option")
		game.ui.bullfrog_exit.pressed.emit()
		finish_exit(true)
		need(not is_instance_valid(game.bullfrog) and game.map_id == "bg_jjangpu" and game.lookup("progress_bullfrog_win") == 2,
			"quitting a rematch does not replay or erase the previous loss")

	setup_field("bg_pond02", Vector2(708,416))
	if not begin("ev_flower1_5_5_3"):
		await cleanup()
		return
	await play("lose")
	need(game.saved_disk.has("bullfrog_pending_return") and game.saved_disk.get("current_map") == "bg_jjangpu",
		"completed loss bookmarks the safe bank before the results choice")
	# Close before choosing a route, then resume the result and choose home.
	game.queue_free()
	await process_frame
	game = GameScene.instantiate()
	root.add_child(game)
	game.set_physics_process(false)
	game.smoke_mode = false # Use production save cadence with the isolated test filename.
	game.vm.abort()
	game.vm.abort()
	finish_exit(false)
	need(game.map_id == "bg_pond00" and str(game.lookup("progress_status")).contains("돌아가") and not game.saved_disk.has("bullfrog_pending_return"),
		"reopening the result and choosing home saves the authored near bank route")
	await reopen_field()
	var fairies: Array = game.actor_list("fairy1")
	if need(game.map_id == "bg_pond00" and not fairies.is_empty(), "fairy survives reopen on the near bank"):
		var f: Variant = fairies[0]
		game.player.position = f.position + Vector2(0, -18)
		game.camera_damping = 0.0
		game._update_camera(dt)
		game._sync_field_hints()
		for hint: Dictionary in game.ui.field_hints:
			if hint["event"] == "ev_char_fairy1":
				game.tap_field(hint["at"])
				break
		if need(game.vm.active() and game.vm.top_id == "ev_char_fairy1", "tap restored fairy to return for a rematch"):
			finish_exit(true)
			need(game.map_id == "bg_pond02" and game.lookup("progress_bullfrog_win") == 2,
				"same authored fairy returns the player to the pond after reopening")

	var arena := Arena.new()
	need(arena.configure(game.data, "bg_pond01"), "counter-miss harness uses the real pond")
	var miss := Battle.new()
	miss.start(arena, 3)
	miss.ally = arena.start + Vector2i.RIGHT
	miss.dodges = 3
	miss.enter(P.COUNTER, miss.sec("counter_window_sec"))
	for _i in 1000:
		miss.tick(dt)
		if miss.phase == P.WAIT:
			break
	need(miss.lives == 2 and miss.dodges == 0 and miss.sets_cleared == 0, "missing the counter costs one life and resets the set")
	await cleanup()

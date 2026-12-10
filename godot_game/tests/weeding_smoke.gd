extends SceneTree

const Game := preload("res://game.tscn")
const MAP := "bg_jjangpu"
const STORY := "ev_jjangpu_weeding_story"
const REPLAY := "ev_jjangpu_weeding_replay"
var game
var checks := 0
var failures := 0

func _initialize() -> void:
	call_deferred("run")

func need(test: bool, reason: String) -> void:
	checks += 1
	if not test:
		failures += 1
		push_error(reason)

func click(node: Control, at: Vector2) -> void:
	await process_frame
	var point := node.get_global_transform_with_canvas() * at
	for pressed in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = pressed
		event.position = point
		event.global_position = point
		root.push_input(event, true)
	await process_frame

func run() -> void:
	var save := OS.get_environment("JJANG_GODOT_TEST_SAVE")
	if not save.is_absolute_path() or not save.get_file().begins_with("jjang-smoke-"):
		quit(3)
		return
	root.size = Vector2i(640,480)
	game = Game.instantiate()
	root.add_child(game)
	game.set_physics_process(false)
	game.startup_phase = 2
	game.vm.abort()
	game.session["gamestart"] = 2
	game.session["field_boot_ready"] = 1
	game.save_data.erase("progress_weeding_unlocked")
	need(game.load_map(MAP, Vector2(590, 2144)), "open daycare map")
	need(game.vm.start(REPLAY), "start authored locked replay")
	game.vm.update(0.01)
	need(not is_instance_valid(game.weeding) and game.session["weeding_result"] == "locked", "ordinary play cannot skip story unlock")

	need(game.vm.start(STORY), "start authored story event")
	game.vm.update(0.01)
	var board: Control = game.weeding
	if not is_instance_valid(board):
		need(false, "weeding board created")
		quit(1)
		return
	need(game.field_activity_active() and game.vm.prompt == "activity" and not game.options_button.visible, "board captures gameplay, awaits result")
	game.vm.confirm()
	game.vm.update(60.0)
	board.tick(60.0)
	need(game.vm.active() and not board.done and board.remaining == 25.0, "no timer or dialogue skip in story")
	var original_pos: Vector2 = game.player.position
	need(board.grass.all(func(t): return is_instance_valid(t)), "existing grass art loaded")
	if DisplayServer.get_name() != "headless":
		await process_frame
		await RenderingServer.frame_post_draw
		var im := root.get_texture().get_image()
		need(im.get_width() == 640 and im.get_height() == 480, "displayed at 640 by 480")
		need(im.get_pixel(12, 80).is_equal_approx(Color("#eee3ba")), "actual render shows garden overlay")
		var dest := OS.get_environment("JJANG_WEED_SCREENSHOT")
		if not dest.is_empty():
			need(im.save_png(dest) == OK, "saved weeding screenshot")
	await click(board, board.plot_rect(0).get_center())
	await click(board, board.plot_rect(0).get_center())
	need(board.pulled == 1 and not board.clue_found, "two taps on the same actual GUI target count only once")
	for i in range(1, 5):
		await click(board, board.plot_rect(i).get_center())
	need(board.done and board.clue_found and board.treasures == 1, "fifth valid tap always reveals one treasure")
	need(game.lookup("progress_weeding_unlocked", 0) == 0, "unlock only after taking the result")
	await click(board, board.back.position + board.back.size / 2.0)
	game.vm.update(0.01)
	need(not game.vm.active() and not game.field_activity_active() and game.player.position == original_pos, "continue the same event at the same map position")
	need(game.lookup("progress_weeding_unlocked", 0) == 1 and game.session["weeding_result"] == "cleared", "story result and unlock recorded")
	var saved = JSON.parse_string(FileAccess.get_file_as_string(save))
	need(saved is Dictionary and saved.get("progress_weeding_unlocked") == 1, "unlock persists to an isolated save")

	need(game.vm.start(REPLAY), "start authored unlocked replay")
	game.vm.update(0.01)
	board = game.weeding
	board.tick(60.0)
	need(board.remaining == 25.0 and not board.running, "timer starts on first pull, not on open")
	var ordinary: int = 0
	while ordinary in board.prizes:
		ordinary += 1
	await click(board, board.plot_rect(ordinary).get_center())
	var treasure: int = board.prizes[0]
	await click(board, board.plot_rect(treasure).get_center())
	need(board.score == 4 and board.treasures == 1, "a weed gives one point and treasure gives three")
	board.tick(30.0)
	need(board.done and board.remaining == 0.0, "timer expires and freezes tapping")
	board.pull(board.prizes[1])
	need(board.score == 4, "can't score after end")
	await click(board, board.back.position + board.back.size / 2.0)
	game.vm.update(0.01)
	need(game.save_data.get("weeding_best") == 4 and game.session["weeding_score"] == 4, "completed replay stores record, not story progress")
	var prefs = JSON.parse_string(FileAccess.get_file_as_string(save + ".prefs"))
	need(prefs is Dictionary and prefs.get("weeding_best") == 4, "record persisted independently")
	game._load_save()
	need(game.save_data.get("weeding_best") == 4, "record reloads")
	game.vm.start(REPLAY)
	game.vm.update(0.01)
	board = game.weeding
	for j in board.PLOTS:
		board.pull(j)
	need(board.between_beds > 0.0 and not board.done, "first cleared bed transitions")
	board.tick(1.0)
	need(board.bed == 1 and board.used.is_empty(), "second bed refreshes every plot")
	board.leave()
	game.vm.update(0.01)
	need(game.save_data.get("weeding_best") == 4 and game.session["weeding_result"] == "cancelled", "cancel does not write a higher record")
	game.vm.start(STORY)
	game.vm.update(0.01)
	game.vm.abort()
	need(not game.vm.active() and not game.field_activity_active(), "abort clears board, restores field")
	game.queue_free()
	await process_frame
	print("Weeding smoke: ", checks, " checks, ", failures, " failures")
	quit(0 if failures == 0 else 1)

extends SceneTree
## Executed in a disposable checkout by test_editor_workflow.py.
var game
var failures: Array[String] = []

func _initialize() -> void:
	call_deferred("probe")

func need(ok: bool, label: String) -> void:
	if not ok:
		failures.append(label)
		push_error(label)

func tick(count: int) -> void:
	for _i in count:
		game._physics_process(1.0 / 60.0)

func touch(at: Vector2) -> void:
	var input := InputEventMouseButton.new()
	input.button_index = MOUSE_BUTTON_LEFT
	input.pressed = true
	input.position = game._world_to_hud(at)
	game._unhandled_input(input)

func flower_hint() -> bool:
	return game.ui.field_hints.any(func(h: Dictionary) -> bool: return h.get("event") == "ev_flower1_talk")

func probe() -> void:
	game = load("res://game.tscn").instantiate()
	root.add_child(game)
	game.set_physics_process(false)
	need(game.preview_mode and game.saved_disk.is_empty() and not game.write_save(), "preview is isolated from the normal save")
	var args := OS.get_cmdline_user_args()
	if "--probe-story-music" in args:
		need(game.vm.top_id == "ev_flower1_4_1" and game.map_id == "bg_jjangpu", "Studio starts the real story event")
		for _frame in 300:
			if game.vm.prompt == "talk":
				game.action()
			if game.music_pending_key == "cheongyo_05" or game.music_key == "cheongyo_05":
				break
			tick(1)
		if game.music_pending_key == "cheongyo_05":
			game.music_fx.custom_step(0.36)
		need(game.music_key == "cheongyo_05" and game.music.stream is AudioStreamMP3, "the story queues and plays the original registered music in source preview")
		game.music_stop({"fade_out": 0.0})
		game.music.stream = null
		await create_timer(0.2).timeout
	elif "--probe-box-positive" in args or "--probe-box-negative" in args:
		var unlocked := "--probe-box-positive" in args
		var original := Rect2(640, 2112, 48, 48)
		need(game.map_id == "bg_jjangpu" and not game.vm.active(), "the linked scene is not force-started")
		need(original.has_point(game.player.position) and game._walkable(game.player.position, false), "default preview starts on the mask inside the flower box")
		tick(2)
		need(flower_hint() == unlocked, "actual hint respects the original ground progress condition")
		touch(Vector2(625, 2136))
		need(not game.vm.active(), "a tap outside the original box does not start it")
		touch(Vector2(664, 2136))
		need((game.vm.active() and game.vm.top_id == "ev_flower1_talk") == unlocked, "the same original box touch respects a locked/unlocked condition")
		if unlocked:
			tick(2)
			need(game.vm.stack.any(func(row: Dictionary) -> bool: return row.get("id") == "ev_flower1_3"), "the existing staged value takes the correct nested dialogue branch")
	elif "--probe-box-approach" in args:
		var from := Vector2(635, 2157)
		need(game.player.position == from and not game.vm.active(), "manual coordinates start outside the original box")
		tick(1)
		need(not flower_hint(), "the original hint is hidden outside")
		touch(Vector2(661, 2157))
		tick(30)
		need(not game.vm.active() and flower_hint(), "one touch walks into the box without force-starting the dialogue")
		touch(Vector2(661, 2157))
		need(game.vm.active() and game.vm.top_id == "ev_flower1_talk", "next touch activates the real event")
	elif "--probe-box-auto" in args:
		need(game.map_id == "bg_baseball1" and not game.vm.active(), "baseball starts on the field, not in a forced event")
		tick(1)
		need(game.vm.active() and game.vm.top_id == "ev_baseball_play", "the original contact box runs automatically")
		tick(300)
		need(is_instance_valid(game.baseball), "actual native baseball activity starts")
		if is_instance_valid(game.baseball):
			game.baseball.carries.assign([90.0, 110.0, 150.0])
			game.store_baseball_record()
			need(game.save_data.get("baseball_records", []).size() == 1 and game.saved_disk.is_empty(), "a practice result stays only in memory")
		need(game._save_preferences() and not game.write_save(), "preview preference and save writes do not touch the real file")
	else:
		need(game.vm.active() and game.vm.top_id == "ev_flower1_talk" 			and game.map_id == "bg_jjangpu" and game.player.position == Vector2(661, 2142) 			and game.lookup("progress_flower1_1") == 1003 and game.lookup("progress_wateringcan") == 1002,
			"default direct preview still force-starts the requested scene with both overrides")
	print("STUDIO_PREVIEW: ", "PASS" if failures.is_empty() else "FAIL")
	game.queue_free()
	await process_frame
	quit(0 if failures.is_empty() else 1)

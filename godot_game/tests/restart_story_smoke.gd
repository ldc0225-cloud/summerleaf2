extends SceneTree
const Game := preload("res://game.tscn")
var checks := 0
var failures: Array[String] = []

func _initialize() -> void:
	call_deferred("run")

func need(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures.append(message)
		push_error(message)

func run() -> void:
	var save := OS.get_environment("JJANG_GODOT_TEST_SAVE")
	if save.is_empty() or not save.get_file().begins_with("jjang-smoke-") or save.begins_with("user://"):
		quit(3)
		return
	var fixture := FileAccess.open(save, FileAccess.WRITE)
	fixture.store_string(JSON.stringify({"mainprogress":"010900","racing_records":{"bg_circurt01:1":{"time_sec":25.4}},"smooth":true}))
	fixture.close()
	var game = Game.instantiate()
	root.add_child(game)
	current_scene = game
	game.set_physics_process(false)
	need(game.save_data.get("mainprogress") == "010900", "loads isolated fixture")
	game.ui.toggle_options()
	game.ui.options_restart.pressed.emit()
	need(game.ui.restart_panel.visible and FileAccess.file_exists(save), "opening separate confirmation never alters progress")
	game.ui.restart_no.pressed.emit()
	need(not game.ui.restart_panel.visible and FileAccess.file_exists(save), "cancel preserves test save")
	var silence := AudioStreamWAV.new()
	silence.format = AudioStreamWAV.FORMAT_16_BITS
	var samples := PackedByteArray()
	samples.resize(44100)
	silence.data = samples
	game.music.stream = silence
	game.music.play()
	game.set_music_enabled(false)
	game.set_display_present_mode("integer")
	need(game.music.stream_paused, "music mute pauses an actual active stream")
	need(root.content_scale_stretch == Window.CONTENT_SCALE_STRETCH_INTEGER, "integer scaling applies to actual runtime")
	game.ui.options_restart.pressed.emit()
	game.ui.restart_yes.pressed.emit()
	for _frame in 12:
		await process_frame
		if current_scene != null and current_scene != game:
			break
	var replacement = current_scene
	if is_instance_valid(replacement) and replacement != game:
		replacement.set_physics_process(false)
	need(not FileAccess.file_exists(save) and is_instance_valid(replacement) and replacement != game, "confirmed action restarts the game using only the isolated save")
	if is_instance_valid(replacement) and replacement != game:
		need(replacement.save_data.get("mainprogress") == "010100", "new run starts at the original beginning")
		need(replacement.save_data.get("racing_records", {}).has("bg_circurt01:1"), "personal minigame records survive story restart")
		need(replacement.save_data.get("music_enabled") == false and replacement.save_data.get("display_present_mode") == "integer",
			"user preferences survive restart")
	print("RESTART_STORY checks=", checks, " failures=", failures)
	quit(0 if failures.is_empty() else 1)

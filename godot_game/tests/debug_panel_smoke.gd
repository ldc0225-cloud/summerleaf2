extends SceneTree
const Game := preload("res://game.tscn")
var game
var failures: Array[String] = []
var checks := 0

func _initialize() -> void:
	call_deferred("run")

func need(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append(label)
		push_error(label)

func pad(code: JoyButton) -> void:
	var event := InputEventJoypadButton.new()
	event.button_index = code
	event.pressed = true
	Input.parse_input_event(event)
	var release := InputEventJoypadButton.new()
	release.button_index = code
	Input.parse_input_event(release)
	Input.flush_buffered_events()

func keyboard_f3() -> void:
	var event := InputEventKey.new()
	event.physical_keycode = KEY_F3
	event.pressed = true
	Input.parse_input_event(event)
	Input.flush_buffered_events()

func run() -> void:
	create_timer(8.0).timeout.connect(func(): quit(1))
	var path := OS.get_environment("JJANG_GODOT_TEST_SAVE")
	if not path.get_file().begins_with("jjang-smoke-"):
		quit(3)
		return
	game = Game.instantiate()
	root.add_child(game)
	game.set_physics_process(false)
	game.startup_phase = 2
	game.vm.abort()
	game.session["gamestart"] = 2
	game.load_map("bg_jjangpu", Vector2(880, 2304))
	game.ui.set_fade(0.0, 0.0)
	await process_frame
	var panel = game.debug_panel
	var report: String = game.perf.latest_report()
	var save_before: Dictionary = game.save_data.duplicate(true)
	var frame_before: Vector2i = game.view.size
	need(not panel.is_open() and not panel.meter.visible, "all debug visuals off by default")
	pad(JOY_BUTTON_BACK)
	need(panel.is_open() and game.paused and not game.ui.options.visible, "Select opens debug only")
	pad(JOY_BUTTON_A)
	need(panel.meter.visible and not game.perf.active, "A selects FPS, not file logging")
	pad(JOY_BUTTON_DPAD_DOWN)
	pad(JOY_BUTTON_A)
	need(panel.show_zones, "D-pad and A toggle zone display")
	pad(JOY_BUTTON_DPAD_DOWN)
	pad(JOY_BUTTON_A)
	need(panel.shear_mode == 1, "shear can be explicitly disabled")
	pad(JOY_BUTTON_A)
	need(panel.shear_mode == 2, "shear can be explicitly enabled")
	pad(JOY_BUTTON_DPAD_DOWN)
	pad(JOY_BUTTON_A)
	pad(JOY_BUTTON_A)
	need(panel.tilt_mode == 2, "tilt can be explicitly enabled")
	pad(JOY_BUTTON_DPAD_DOWN)
	pad(JOY_BUTTON_A)
	need(panel.zoom_mode == 1, "zoom can be set to 1x")
	await process_frame
	await process_frame
	need(panel.panel.get_global_rect().end.y <= game.ui.get_global_rect().end.y, "debug menu fits 4:3 screen")
	var shot := OS.get_environment("JJANG_DEBUG_SHOT")
	if not shot.is_empty():
		await RenderingServer.frame_post_draw
		need(root.get_texture().get_image().save_png(shot + "-menu.png") == OK, "rendered debug menu")
	pad(JOY_BUTTON_B)
	need(not panel.is_open() and not game.paused and panel.meter.visible, "B closes menu but leaves FPS visible")
	game._project_world()
	need(game.world.transform.y.x != 0.0 and is_equal_approx(game.last_tilt, 0.5), "real world shows shear and tilt")
	need(game.view.size == Vector2i(640, 480) and game.zoom == game.FIELD_ZOOM, "actual zoom raster changes, authored zoom intact")
	var point := Vector2(880, 2304)
	need(game.screen_to_world(game._world_to_hud(point)).distance_to(point) < 0.01, "touch projection remains correct")
	need(game.save_data == save_before and game.perf.latest_report() == report and not game.perf.active, "no debug setting in save and no log written")
	panel._reset_window()
	var sample_start := Time.get_ticks_usec() - 60 * 16667
	for i in 61:
		panel.sample_frame(sample_start + i * 16667)
	need(panel.meter.text.begins_with("60 FPS") and "16.7 ms" in panel.meter.text, "meter shows observed FPS and worst frame")
	if not shot.is_empty():
		await process_frame
		await RenderingServer.frame_post_draw
		need(root.get_texture().get_image().save_png(shot + "-hud.png") == OK, "rendered diagnostic HUD")
	var started: bool = game.vm.start("ev_intro_scene")
	game._project_world()
	need(started and game.view.size == frame_before, "camera overrides suspended for authored events")
	pad(JOY_BUTTON_BACK)
	need(panel.is_open() and panel.buttons[4].disabled, "debug meter accessible during events; camera controls disabled")
	pad(JOY_BUTTON_BACK)
	game.vm.abort()
	pad(JOY_BUTTON_START)
	need(game.ui.options.visible and not panel.is_open(), "Start keeps opening ordinary settings")
	pad(JOY_BUTTON_BACK)
	need(game.ui.options.visible and game.paused and not panel.is_open(), "Select does not stack two menus")
	pad(JOY_BUTTON_START)
	need(not game.paused, "closing ordinary settings resumes")
	need(game._start_fishing({"pond": "jjangpu_water1", "standalone": true}), "start real standalone fishing")
	pad(JOY_BUTTON_BACK)
	need(panel.is_open() and game.paused and is_instance_valid(game.fishing), "Select opens over fishing without sending an exit to fishing")
	pad(JOY_BUTTON_A)
	need(not panel.meter.visible and is_instance_valid(game.fishing), "A changes only FPS while modal")
	keyboard_f3()
	need(not panel.is_open() and not game.paused and is_instance_valid(game.fishing), "F3 closes and resumes the same fishing round")
	game._close_fishing()
	print("DEBUG_PANEL checks=%d failures=%s" % [checks, failures])
	game.queue_free()
	await process_frame
	quit(0 if failures.is_empty() else 1)

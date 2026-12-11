extends SceneTree

const Game := preload("res://game.tscn")
const Pace := preload("res://runtime/field_pace.gd")
var checks := 0
var failures: Array[String] = []

func _initialize() -> void:
	call_deferred("run")

func need(ok: bool, title: String) -> void:
	checks += 1
	if not ok:
		failures.append(title)
		push_error(title)

func run() -> void:
	var save := OS.get_environment("JJANG_GODOT_TEST_SAVE")
	if not save.get_file().begins_with("jjang-smoke-"):
		quit(3)
		return
	var game = Game.instantiate()
	root.add_child(game)
	game.set_physics_process(false)
	game.startup_phase = 2
	game.vm.abort()
	game.session["gamestart"] = 2
	game.session["field_boot_ready"] = 1
	game.save_data["mainprogress"] = "010200"
	need(game.load_map("bg_jjangpu", Vector2(720, 2000)), "uses the same original market terrain")
	for physics_hz: int in [30, 60, 120]:
		# Each simulated pace run is an independent single click.
		game._clear_ground_feedback()
		game.player.position = Vector2(720, 2000)
		game.camera_damping = 0.0
		game._update_camera(0.0)
		var tap := InputEventMouseButton.new()
		tap.position = game._world_to_hud(Vector2(850, 2000))
		tap.button_index = MOUSE_BUTTON_LEFT
		tap.pressed = true
		game._unhandled_input(tap)
		for _i in physics_hz:
			game._physics_process(1.0 / physics_hz)
		var distance: float = game.player.position.x - 720.0
		need(is_equal_approx(distance, 75.0), "one second of real field tap at %dHz matches Pygame: %.2fpx" % [physics_hz, distance])
	need(is_equal_approx(Pace.grid_speed(Vector2(5, 5)), sqrt(50.0) * 12.0), "diagonal path pace preserves original five ticks per cell")
	game.player.select_animation("walk")
	need(is_equal_approx(game.player.anim_interval, 0.15), "original walking frame holds for 150ms")
	game.player.select_animation("jump")
	need(is_equal_approx(game.player.anim_interval, 0.28), "authored jumping frame holds for 280ms")
	var effect_time: float = game.animation_step({"type":"ANIM_ONCE","name":"escape01","pos":[540,1990]})
	var frame_count: int = game.data.object_frames(game.data.objects["escape01"]).size()
	need(frame_count > 0 and is_equal_approx(effect_time, frame_count * 0.15), "intro waits for the original 150ms per visual effect frame")
	var custom: float = game.animation_step({"type":"ANIM_ONCE","name":"escape01","pos":[540,1990],"frame_ms":200,"speed":2.0})
	need(is_equal_approx(custom, frame_count * 0.1), "event frame interval and speed multiplier both work")
	need(game.animation_step({"type":"ANIM_ONCE","name":"escape01","pos":[540,1990],"wait":false}) == 0.0,
		"explicit parallel visual effects do not delay the story")
	print("FIELD_PACE checks=", checks, " failures=", failures)
	game.music_stop({"fade_out":0.0})
	game.music.stream = null
	await create_timer(0.2).timeout
	game.queue_free()
	await process_frame
	quit(0 if failures.is_empty() else 1)

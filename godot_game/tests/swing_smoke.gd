extends SceneTree

const Game := preload("res://game.tscn")
const Ride := preload("res://runtime/swing_ride.gd")
var game
var checks := 0
var failed: Array[String] = []

func _initialize() -> void:
	call_deferred("run")

func need(ok: bool, title: String) -> bool:
	checks += 1
	if not ok:
		failed.append(title)
		push_error(title)
	return ok

func step(n: int) -> void:
	for _i in n:
		game._physics_process(1.0 / 60.0)

func press(is_down: bool, pointer := false) -> void:
	var event: InputEvent
	if pointer:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		event = e
	else:
		var e := InputEventJoypadButton.new()
		e.button_index = JOY_BUTTON_A
		event = e
	event.pressed = is_down
	if is_down:
		game._unhandled_input(event)
	else:
		# An owned release is valid even when it crosses a visible button.
		game._input(event)

func enter_ride() -> bool:
	game.player.position = Vector2(810, 1908)
	game.prior_zones.clear()
	game.action()
	step(18)
	return need(game.swing.state == Ride.State.RIDE and game.ui.swing_exit.visible, "original swing zone reaches mounted ride")

func run() -> void:
	var save := OS.get_environment("JJANG_GODOT_TEST_SAVE")
	if save.is_empty() or not save.get_file().begins_with("jjang-smoke-"):
		quit(3)
		return
	game = Game.instantiate()
	root.add_child(game)
	game.set_physics_process(false)
	game.startup_phase = 2
	game.vm.abort()
	game.ui.set_fade(0.0, 0.0)
	game.session["gamestart"] = 2
	game.session["field_boot_ready"] = 1
	game.save_data["mainprogress"] = "010200"
	game.save_data["progress_flower1_1"] = 1009
	game.load_map("bg_jjangpu", Vector2(810,1908))
	need(is_instance_valid(game.swing) and game.swing.poses[0] != null and not game.swing.active(), "original seat art is visible when idle")
	game.place({"target":"dani_k","pos":[810,1895]})
	game.follow({"follower":"dani_k","leader":"player"},true)
	if not enter_ride():
		quit(1)
		return
	need(not game.actor_list("dani_k")[0].visible and not game.write_save(), "riding suppresses followers and saves")
	need(game.player.height_offset >= 10.0, "mounted character uses the seat height")
	step(215)
	need(not game.swing.active() and game.player.height_offset == 0.0, "without pumping, automatically dismounts")
	if not enter_ride():
		quit(1)
		return
	for i in 38:
		press(true, i % 2 == 0)
		press(false, i % 2 == 0)
		step(6)
		if game.swing.power >= 0.96:
			break
	need(game.swing.power >= 0.75, "alternating pointer and joypad taps gain power")
	for _i in 105:
		if game.swing.jump_ready():
			break
		step(1)
	need(game.swing.jump_ready(), "back peak opens original hold window")
	press(true, true)
	step(4)
	press(false, true)
	need(game.swing.state == Ride.State.RIDE and game.swing.press_at < 0, "short hold counts as a pump, not a jump")
	for _i in 125:
		if game.swing.jump_ready():
			break
		if _i % 7 == 0:
			press(true)
			press(false)
		step(1)
	press(true)
	need(game.swing.press_at >= 0.0, "hold at back peak starts timed jump")
	for _i in 110:
		if game.swing.depth_ratio >= 0.98:
			break
		step(1)
	press(false)
	need(game.swing.state == Ride.State.JUMP and game.swing.jump_level >= 1 and game.swing.jump_level <= 10, "front release sends the rider into a graded jump")
	var destination: Vector2 = game.swing.to
	step(35)
	need(not game.swing.active() and game.player.position == destination and game.player.ground_jump == 0, "lands on the walkable field")
	need(game.actor_list("dani_k")[0].visible and game.actor_list("dani_k")[0].following == game.player, "party rejoins without changing the roster")
	if not enter_ride():
		quit(1)
		return
	var shot := OS.get_environment("JJANG_SWING_SCREENSHOT")
	if not shot.is_empty():
		await RenderingServer.frame_post_draw
		var frame := root.get_texture().get_image()
		need(frame != null and frame.save_png(shot) == OK, "rendered original swing and HUD")
	game.ui.swing_exit.pressed.emit()
	need(not game.swing.active() and not game.ui.swing_exit.visible and game.player.position == Vector2(810,1908), "cancel restores the field entry position")
	print("SWING_SMOKE checks=", checks, " failures=", failed)
	game.queue_free()
	await process_frame
	await process_frame
	quit(0 if failed.is_empty() else 1)

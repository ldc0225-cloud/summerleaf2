extends SceneTree
const Game := preload("res://game.tscn")
var game
var checks := 0
var failures: Array[String] = []

func _initialize() -> void:
	call_deferred("run")

func need(ok: bool, label: String) -> bool:
	checks += 1
	if not ok:
		failures.append(label)
		push_error(label)
	return ok

func click(at: Vector2) -> void:
	var event := InputEventMouseButton.new()
	event.position = at
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = true
	game._unhandled_input(event)

func pose(at: Vector2) -> void:
	game.player.position = at
	game.camera_target = "player"
	game.camera_damping = 0.0
	game._update_camera(1.0 / 60.0)
	game._sync_field_hints()

func named_hint(id: String) -> Dictionary:
	for hint: Dictionary in game.ui.field_hints:
		if hint["event"] == id:
			return hint
	return {}

func has_touch_button(node: Node) -> bool:
	if node is TouchScreenButton:
		return true
	for child in node.get_children():
		if has_touch_button(child):
			return true
	return false

func run() -> void:
	var save := OS.get_environment("JJANG_GODOT_TEST_SAVE")
	if not save.get_file().begins_with("jjang-smoke-"):
		quit(3)
		return
	game = Game.instantiate()
	root.add_child(game)
	game.set_physics_process(false)
	game.startup_phase = 2
	game.vm.abort()
	game.session["gamestart"] = 2
	game.session["field_boot_ready"] = 1
	game.save_data["mainprogress"] = "010200"
	game.save_data["progress_flower1_1"] = 1009
	game.load_map("bg_jjangpu", Vector2(880, 2304))
	game.ui.set_fade(0.0, 0.0)
	need(not has_touch_button(game), "field has no overlaid directional, A or B buttons")
	pose(Vector2(880, 2328))
	need(named_hint("ev_baseball_enter").is_empty(), "out-of-zone player sees no prompt")
	pose(Vector2(880, 2304))
	var hint := named_hint("ev_baseball_enter")
	need(not hint.is_empty() and game.ui.field_hint_sprites[0].visible and game.ui.field_hint_sprites[0].texture != null,
		"original animated push button is visible in authored baseball area")
	click(game._world_to_hud(Vector2(900, 2304)))
	need(not game.vm.active() and game.walk_target != null, "touch outside a nearby zone still moves")
	game._clear_walk_route()
	var shot := OS.get_environment("JJANG_TAP_SCREENSHOT")
	if not shot.is_empty():
		for _i in 20:
			await process_frame
		await RenderingServer.frame_post_draw
		need(root.get_texture().get_image().save_png(shot) == OK, "renders real authored zone icon")
	click(game._world_to_hud(Vector2(866, 2318)))
	game.vm.update(1.0 / 60.0)
	need(game.vm.top_id == "ev_baseball_enter" and game.vm.prompt == "choice" and game.ui.field_hints.is_empty(),
		"one tap inside eligible zone opens original choice and hides icon")
	click(Vector2(10, 10))
	need(game.vm.prompt == "choice", "stray tap doesn't approve an event choice")
	game.ui.no.pressed.emit()
	for _i in 180:
		game.vm.update(1.0 / 60.0)
		if not game.vm.active():
			break
	pose(Vector2(880, 2304))
	hint = named_hint("ev_baseball_enter")
	click(hint.get("at", Vector2.ZERO))
	game.vm.update(1.0 / 60.0)
	need(game.vm.top_id == "ev_baseball_enter" and game.vm.prompt == "choice", "tapping the animated icon opens the same event")
	game.ui.yes.pressed.emit()
	for _i in 1100:
		if game.vm.prompt == "talk":
			game.vm.confirm()
		game._physics_process(1.0 / 60.0)
		if is_instance_valid(game.baseball) and not game.vm.active():
			break
	need(is_instance_valid(game.baseball) and game.map_id == "bg_baseball1", "tap-confirmation enters actual baseball minigame")
	game.vm.abort()
	game.load_map("bg_jjangpu", Vector2(660, 2134))
	game.save_data["progress_flower1_ground"] = 0
	game.session.erase("progress_flower1_ground")
	pose(Vector2(660, 2134))
	need(named_hint("ev_flower1_talk").is_empty(), "story condition suppresses prompting")
	click(game._world_to_hud(Vector2(660, 2134)))
	need(not game.vm.active(), "ineligible progress cannot be skipped by tap")
	game.session["progress_flower1_ground"] = 1
	pose(Vector2(660, 2134))
	need(not named_hint("ev_flower1_talk").is_empty(), "story condition may become eligible from session RESULT")
	click(game._world_to_hud(Vector2(660, 2134)))
	need(game.vm.active() and game.vm.top_id == "ev_flower1_talk", "conditional original story event opens by tap")
	game.vm.abort()
	game.load_map("bg_jjangpu", Vector2(653, 1360))
	game.session.erase("progress_flower1_1")
	game.save_data["progress_flower1_1"] = 1001
	if game.actor_list("flower1_").is_empty():
		game.place({"target":"flower1_", "pos":[653,1360]})
	var plants: Array = game.actor_list("flower1_")
	if not need(not plants.is_empty(), "original object definition installs its interaction"):
		quit(1)
		return
	var flower: Variant = plants[0]
	pose(flower.position + Vector2(-6, 0))
	hint = named_hint("ev_flower1_1")
	need(not hint.is_empty(), "object binding also shows original interaction icon")
	click(hint.get("at", Vector2.ZERO))
	need(game.vm.active() and game.vm.top_id == "ev_flower1_1", "object prompt starts the real first-story event")
	game.vm.abort()
	var jump := InputEventJoypadButton.new()
	jump.button_index = JOY_BUTTON_B
	jump.pressed = true
	game._unhandled_input(jump)
	game._field_move(0.016)
	need(is_zero_approx(game.player.ground_jump), "field has no direct jump control")
	game.animation_step({"target": "player", "anim": "jump", "val": 0.5, "height": 30})
	game.player.update_actor(0.25)
	need(game.player.ground_jump > 20.0, "event-authored jump still plays")
	print("ONE_TAP_SMOKE checks=", checks, " failures=", failures)
	game.queue_free()
	await process_frame
	await process_frame
	quit(0 if failures.is_empty() else 1)

extends SceneTree

const Game := preload("res://game.tscn")
const Lotus := preload("res://runtime/lotus_cross.gd")
const Legacy := preload("res://runtime/legacy_data.gd")
var game
var checks := 0
var failed: Array[String] = []
var dt := 1.0 / 60.0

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
		game._physics_process(dt)

func go(index: JoyButton) -> void:
	var button := InputEventJoypadButton.new()
	button.button_index = index
	button.pressed = true
	game._unhandled_input(button)

func click_at(world: Vector2) -> void:
	var local: Vector2 = game.world.transform * world
	var pointer := InputEventMouseButton.new()
	pointer.button_index = MOUSE_BUTTON_LEFT
	pointer.pressed = true
	pointer.position = local * Vector2(game.HUD_SIZE) / Vector2(game.view.size)
	game._unhandled_input(pointer)

func enter(at: Vector2) -> void:
	game.player.position = at
	game.prior_zones.clear()
	step(5)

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
	need(game.load_map("bg_pond02", Vector2(544, 64)), "opens original pond")
	need(is_instance_valid(game.lotus) and not game.lotus.active() and game.lotus.grid.size == Vector2i(5,1), "five original leaves visible before arrival")
	if game.lotus == null:
		quit(1)
		return
	need(game.lotus.land.size() == 3 and not game.lotus.drop_art.is_empty(), "shares original leaf and drop art")
	game.place({"target":"dani_k","pos":[530,64]})
	game.follow({"follower":"dani_k","leader":"player"},true)
	await process_frame
	enter(Vector2(584,53))
	var bridge: Lotus = game.lotus
	need(bridge.state == Lotus.State.ENTER and bridge.side == "a", "walk into the original A event from the bank")
	need(not game.write_save() and not game.actor_list("dani_k")[0].visible, "no saves at temporary leaf positions, followers hidden")
	step(10)
	need(game.player.ground_jump > 0.0 and game.player.visual.position.y < -5.0, "entry actually renders a jump arc")
	step(35)
	need(bridge.state == Lotus.State.PLAY and bridge.tile == Vector2i(0,0), "lands on the first leaf")
	click_at(bridge.center(Vector2i(3,0)))
	need(bridge.tile == Vector2i(0,0), "can't skip leaves")
	go(JOY_BUTTON_DPAD_RIGHT)
	step(29)
	need(bridge.tile == Vector2i(1,0), "D-pad jumps one leaf")
	click_at(bridge.center(Vector2i(2,0)))
	step(29)
	need(bridge.tile == Vector2i(2,0), "click jumps one leaf with moving camera")
	go(JOY_BUTTON_DPAD_RIGHT)
	step(29)
	go(JOY_BUTTON_DPAD_RIGHT)
	step(29)
	click_at(Vector2(800,80))
	need(bridge.state == Lotus.State.EXIT, "click opposite bank from the edge")
	step(80)
	need(not bridge.active() and game.player.position == Vector2(800,80), "walk resumes on the opposite bank")
	need(game.actor_list("dani_k")[0].visible and game.actor_list("dani_k")[0].following == game.player and game.actor_list("dani_k")[0].position.distance_to(game.player.position) < 70.0, "party rejoins on the new bank")
	var saved: Variant = JSON.parse_string(FileAccess.get_file_as_string(save))
	need(saved is Dictionary and Legacy.vec(saved.get("player_pos")) == Vector2(800,80), "saves the dry-bank coordinates")
	need(bridge == game.lotus and bridge.visible, "leaves remain on the map after crossing")
	enter(Vector2(758,62))
	step(40)
	need(bridge.side == "b" and bridge.tile == Vector2i(4,0), "walk into the original B event")
	bridge.rng.seed = 76
	for _i in 150:
		step(1)
		if not bridge.wave.is_empty():
			break
	need(bridge.wave.size() == 3 and bridge.warning_time() == 0.5, "authored warnings and three drops")
	# Keep the original warning and fall clock, choose the occupied leaf for a deterministic hit.
	if not bridge.wave.is_empty():
		if bridge.tile not in bridge.wave:
			bridge.wave[0] = bridge.tile
		step(64)
	need(bridge.stun > 0.0 and bridge.state == Lotus.State.PLAY, "a hit stumbles but doesn't reduce lives or end crossing")
	go(JOY_BUTTON_DPAD_LEFT)
	need(bridge.tile == Vector2i(4,0), "stumble temporarily blocks jumping")
	for _i in 150:
		step(1)
		if bridge.move_ready():
			break
	var shot := OS.get_environment("JJANG_LOTUS_SCREENSHOT")
	if not shot.is_empty():
		await RenderingServer.frame_post_draw
		var frame := root.get_texture().get_image()
		need(frame != null and frame.save_png(shot) == OK, "actual bridge rendered")
	for _i in 5:
		go(JOY_BUTTON_DPAD_LEFT)
		step(29)
	step(60)
	need(not bridge.active() and game.player.position == Vector2(544,64), "B to A crosses and lands on the authored bank")
	enter(Vector2(584,53))
	step(40)
	game.ui.lotus_exit.pressed.emit()
	need(not bridge.active() and game.player.position == Vector2(544,64), "cancel returns to the bank entered from")
	print("LOTUS_SMOKE checks=", checks, " failures=", failed)
	game.queue_free()
	await process_frame
	await process_frame
	quit(0 if failed.is_empty() else 1)

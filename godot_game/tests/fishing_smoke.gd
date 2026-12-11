extends SceneTree

const GameScene := preload("res://game.tscn")
const Fishing := preload("res://runtime/fishing.gd")
var game
var save_path := ""
var checks := 0
var failures: Array[String] = []

func _initialize() -> void:
	call_deferred("run")

func need(outcome: bool, label: String) -> bool:
	checks += 1
	if not outcome:
		failures.append(label)
		push_error("Fishing smoke: " + label)
	return outcome

func ticks(n: int) -> void:
	for _i in n:
		await physics_frame

func press(pressed: bool, pointer := false) -> void:
	if pointer:
		var click := InputEventMouseButton.new()
		click.position = Vector2(root.size) * Vector2(0.50, 0.55)
		click.global_position = click.position
		click.button_index = MOUSE_BUTTON_LEFT
		click.pressed = pressed
		Input.parse_input_event(click)
	else:
		var key := InputEventJoypadButton.new()
		key.button_index = JOY_BUTTON_A
		key.pressed = pressed
		Input.parse_input_event(key)

func zone_entry(accept: bool) -> void:
	game.player.position = Vector2(752, 2304)
	press(true)
	press(false)
	await ticks(3)
	if not need(game.vm.top_id == "ev_jjangpu_fishing" and game.vm.prompt == "choice", "actual map trigger and authored choice"):
		return
	(game.ui.yes if accept else game.ui.no).pressed.emit()
	for _i in 750:
		await physics_frame
		if not game.vm.active():
			break

func screen_has(tint: Color, area: Rect2) -> bool:
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	if not is_instance_valid(image):
		return false
	var scale := Vector2(image.get_size()) / Vector2(320, 240)
	for y in range(floori(area.position.y * scale.y), ceili(area.end.y * scale.y)):
		for x in range(floori(area.position.x * scale.x), ceili(area.end.x * scale.x)):
			var pixel := image.get_pixel(x, y)
			if absf(pixel.r - tint.r) < 0.025 and absf(pixel.g - tint.g) < 0.025 and absf(pixel.b - tint.b) < 0.025:
				return true
	return false

func cast(held_frames: int, pointer: bool) -> void:
	press(true, pointer)
	await ticks(held_frames)
	if held_frames == 60:
		need(game.fishing.charging and game.ui.fishing_tip.text == "던질 힘…", "cast charging shows the original hint")
		need(game.ui.fishing_art.gauge_fill(game.fishing.power_now()) == Rect2(297, 76, 7, 88), "full cast gauge fills upward in the original bounds")
		if not OS.get_environment("JJANG_FISHING_SCREENSHOT").is_empty():
			need(await screen_has(Color8(118, 188, 238), Rect2(297, 87, 7, 70)), "rendered blue fill occupies the original gauge column")
	press(false, pointer)
	for _i in 115:
		await physics_frame
		if is_instance_valid(game.fishing) and game.fishing.phase in [Fishing.Phase.WAIT, Fishing.Phase.BITE]:
			break

func put_fish_at_bobber() -> void:
	# Fix only RNG's shadow position/appearance so the authored bite time and
	# real input/physics still decide whether it is hooked, lost, or caught.
	var fish = game.fishing.fish_pool[0]
	fish.pos = game.fishing.bobber
	fish.life = 12.0
	fish.age = 0.0
	fish.alpha = 1.0
	fish.speed = 0.0
	fish.turns = 0
	fish.leaving = false
	fish.species = {"bite_chance": 1.0}

func run() -> void:
	save_path = OS.get_environment("JJANG_GODOT_TEST_SAVE")
	if save_path.is_empty() or not save_path.get_file().begins_with("jjang-smoke-"):
		push_error("Provide an isolated jjang-smoke-* save in JJANG_GODOT_TEST_SAVE.")
		quit(3)
		return
	game = GameScene.instantiate()
	root.add_child(game)
	# Fresh isolated playing field instead of replaying the intro for each activity.
	# The regular field event opens the new standalone minigame. Reuse the
	# real zone here, but test the retained authored single-catch API.
	for step in game.data.event("ev_jjangpu_fishing").get("steps", []):
		if step.get("cmd") == "start_fishing":
			step.erase("standalone")
	game.startup_phase = 2
	game.vm.abort()
	game.session["gamestart"] = 2
	game.session["field_boot_ready"] = 1
	game.save_data["mainprogress"] = "010200"
	game.save_data["progress_flower1_1"] = 1009
	need(game.load_map("bg_jjangpu", [752, 2304]), "opens original pond map")
	game.place({"target": "dani_k", "pos": [734, 2300]})
	game.follow({"follower": "dani_k", "leader": "player"}, true)

	await zone_entry(false)
	need(not is_instance_valid(game.fishing) and not game.ui.fishing_exit.visible, "declining starts no session or exit button")

	await zone_entry(true)
	if not need(is_instance_valid(game.fishing), "accepting starts real fishing activity"):
		quit(1)
		return
	var party: Array = game.actor_list("dani_k")
	need(game.ui.fishing_exit.visible and not game.options_button.visible, "only the activity exit affordance is shown")
	need(party.size() == 1 and not party[0].visible and game.save_data["event_followers"].size() == 1, "fishing suppresses the follower without deleting it")
	need(game.fishing.overlay.texture != null and game.fishing.stand.is_equal_approx(Vector2(459, 1094)), "original rod art and pond data load")
	need(game.ui.fishing_art.visible and not game.ui.fishing_success.visible, "entry shows the fishing art and no result yet")
	need(not game.write_save(), "cannot save at the activity-only position")
	Input.action_press("go_right")
	await ticks(18)
	Input.action_release("go_right")
	need(game.player.position.is_equal_approx(game.fishing.stand), "field movement is locked while fishing")

	game.fishing.rng.seed = 173
	await cast(4, true)
	if not need(is_instance_valid(game.fishing), "pointer cast keeps the activity open"):
		quit(1)
		return
	need(game.fishing.phase in [Fishing.Phase.WAIT, Fishing.Phase.BITE], "pointer short cast lands")
	var near: float = game.fishing.line_to.x
	if game.fishing.phase == Fishing.Phase.BITE:
		await ticks(62)
	press(true)
	press(false)
	await ticks(23)
	need(game.fishing.phase == Fishing.Phase.CHARGE, "tap before bite retrieves the float")
	await cast(60, false)
	need(game.fishing.line_to.x > near + 55.0, "long gamepad hold casts farther")
	if game.fishing.phase == Fishing.Phase.WAIT:
		put_fish_at_bobber()
		await ticks(3)
	var escaped = game.fishing.hooked
	if need(escaped != null, "a fish takes the bait before the missed hook"):
		for other in game.fishing.fish_pool:
			if other != escaped:
				other.life = 0.0
				other.alpha = 0.0
				other.delay = 3.0
	await ticks(61)
	need(game.fishing.phase == Fishing.Phase.WAIT and game.fishing.hooked == null and escaped != null and escaped.leaving, "missing the bite window lets a fish escape")
	if game.fishing.phase == Fishing.Phase.WAIT:
		put_fish_at_bobber()
		await ticks(3)
	need(game.fishing.phase == Fishing.Phase.BITE, "a nearby fish causes a real bite")
	need(game.ui.fishing_art.line_color() == Color8(200, 120, 100) and game.ui.fishing_art.bobber_radius() >= 5.0,
		"bite turns the line warm and visibly enlarges the bobber")
	need(game.fishing.rod_offset() == (Vector2(26, -19) if game.fishing.overlay_frame == 0 else Vector2(22, -20)),
		"rod offset tracks the current tension asset frame")
	press(true)
	press(false)
	await ticks(4)
	need(game.fishing.phase == Fishing.Phase.REEL, "tapping during bite hooks the fish")
	need(game.fishing.rod_offset() == (Vector2(15, -40) if game.fishing.overlay_frame == 0 else Vector2(2, -44)),
		"rod offset tracks the current pull asset frame")
	var visual_check := OS.get_environment("JJANG_FISHING_SCREENSHOT")
	if not visual_check.is_empty():
		await RenderingServer.frame_post_draw
		var frame := root.get_texture().get_image()
		need(frame != null and not frame.is_empty() and frame.save_png(visual_check) == OK, "rendered fishing picture captured")
	for i in 650:
		if not is_instance_valid(game.fishing) or game.fishing.phase in [Fishing.Phase.WON, Fishing.Phase.LOST]:
			break
		if game.fishing.phase == Fishing.Phase.REEL and i % 5 == 0:
			press(true)
			press(false)
		await physics_frame
	need(is_instance_valid(game.fishing) and game.fishing.phase == Fishing.Phase.WON, "reel only when the fish is not struggling")
	await ticks(2)
	need(game.ui.fishing_success.visible and game.ui.fishing_success.text == "낚시 성공!" and game.ui.fishing_tip.text == "잡았다!",
		"success briefly shows the original green header and bottom caption")
	if not visual_check.is_empty():
		need(await screen_has(Color8(140, 255, 170), Rect2(107, 9, 106, 25)), "rendered success banner has the original green")
	await ticks(260)
	need(not is_instance_valid(game.fishing) and game.player.position.distance_to(Vector2(780, 2304)) < 2.0, "win uses actual authored field exit")
	need(game.save_data.get("progress_fishing_win") == 1, "win records the authored progress flag")
	var after: Array = game.actor_list("dani_k")
	need(after.size() == 1 and after[0].visible and after[0].following == game.player, "return restores the same party")

	await zone_entry(true)
	if not need(is_instance_valid(game.fishing), "can start a second fishing session"):
		quit(1)
		return
	game.ui.fishing_exit.pressed.emit()
	await ticks(145)
	need(not is_instance_valid(game.fishing) and not game.ui.fishing_exit.visible and not game.ui.fishing_art.visible
		and not game.ui.fishing_success.visible and game.camera_target == "player", "manual exit removes the whole HUD and returns camera")
	need(game.save_data.get("progress_fishing_win") == 1, "leaving does not erase the earlier catch")

	game.save_data.erase("progress_fishing_win")
	await zone_entry(true)
	if not need(is_instance_valid(game.fishing), "entry works after a manual exit"):
		quit(1)
		return
	await cast(60, false)
	if game.fishing.phase == Fishing.Phase.WAIT:
		put_fish_at_bobber()
		await ticks(3)
	press(true)
	press(false)
	for _i in 100:
		await physics_frame
		if game.fishing.phase == Fishing.Phase.STRUGGLE:
			break
	need(game.fishing.phase == Fishing.Phase.STRUGGLE, "hooked fish can struggle")
	for _i in 6:
		press(true)
		press(false)
		await physics_frame
	need(game.fishing.phase == Fishing.Phase.LOST, "spamming while the fish struggles can break the line")
	await ticks(240)
	need(not is_instance_valid(game.fishing) and not game.save_data.has("progress_fishing_win"), "loss returns to the field without awarding a win")
	print("JJANG_FISHING checks=", checks, " failures=", failures)
	game.queue_free()
	await process_frame
	await process_frame
	quit(0 if failures.is_empty() else 1)

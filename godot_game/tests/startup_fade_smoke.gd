extends SceneTree

const Game := preload("res://game.tscn")
const OPENING := "ev_gl_post_demo_mainprogress_sample"
var game
var failures: Array[String] = []
var checks := 0
var output := ""

func _initialize() -> void:
	call_deferred("run")

func need(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append(label)
		push_error(label)

func capture(file: String) -> Image:
	if DisplayServer.get_name() == "headless":
		return null
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	if not output.is_empty():
		need(image.save_png(output.path_join(file + ".png")) == OK, "captures rendered " + file)
	return image

func rgb_max(image: Image) -> float:
	var peak := 0.0
	for y in range(0, image.get_height(), 7):
		for x in range(0, image.get_width(), 7):
			var pixel := image.get_pixel(x, y)
			peak = maxf(peak, maxf(maxf(pixel.r, pixel.g), pixel.b))
	return peak

func tap(at: Vector2) -> void:
	var press := InputEventMouseButton.new()
	press.position = root.get_final_transform() * at
	press.global_position = press.position
	press.pressed = true
	press.button_index = MOUSE_BUTTON_LEFT
	# Use the window's native input path so Control button press/release and
	# one-touch mouse emulation compete in exactly the same order as play.
	Input.parse_input_event(press)
	var release := press.duplicate() as InputEventMouseButton
	release.pressed = false
	Input.parse_input_event(release)

func wait_demo() -> void:
	for _frame in 900:
		await physics_frame
		if game.vm.can_skip():
			return
	need(false, "the original demo reaches its touch-to-exit point")

func leave_demo() -> void:
	await wait_demo()
	var actor: Node2D = game.actor_list("summer_k")[0]
	var prev_player: Vector2 = game.player.position
	var prev_follower: Vector2 = actor.position
	tap(Vector2(150, 160))
	var mid_exit := false
	for _frame in 180:
		await physics_frame
		if game.ui.fade.color.a > 0.72 and game.ui.fade.color.a < 0.94:
			mid_exit = true
			break
	need(mid_exit and game.demo_exiting and game.startup_phase == 1, "touch starts the original demo exit fade")
	need(not game.player.path.is_empty() and game.player.position.distance_to(prev_player) > 15.0,
		"the authored leader keeps walking far into the fade")
	need(actor.position.distance_to(prev_follower) > 6.0 and actor.following == game.player,
		"the real child follower keeps walking during the exit")
	var before_last: Vector2 = game.player.position
	var nearly_black := false
	for _frame in 44:
		await physics_frame
		if game.ui.fade.color.a >= 0.98:
			nearly_black = true
			break
	need(nearly_black and game.player.position.distance_to(before_last) > 1.0,
		"demo motion does not stop in the last visible part of the fade")
	var screen := await capture("demo-covered")
	if screen != null:
		need(rgb_max(screen) < 0.04, "demo exit is visually black before leaving the map")

func run() -> void:
	var save := OS.get_environment("JJANG_GODOT_TEST_SAVE")
	if not save.get_file().begins_with("jjang-smoke-") or FileAccess.file_exists(save):
		quit(3)
		return
	output = OS.get_environment("JJANG_GODOT_SCREENSHOTS")
	game = Game.instantiate()
	root.add_child(game)
	need(game.ui.fade.color == Color.BLACK, "initial scene is covered by opaque black before its first update")
	need(ProjectSettings.get_setting("application/boot_splash/bg_color") == Color.BLACK and
		not ProjectSettings.get_setting("application/boot_splash/show_image"), "engine startup is configured for black without a splash image")
	var cold := await capture("cold-start")
	if cold != null:
		need(rgb_max(cold) < 0.01, "first displayed frame is entirely black")
	var opened := false
	for _frame in 330:
		await physics_frame
		if game.startup_phase == 1 and game.ui.fade.color.a > 0.18 and game.ui.fade.color.a < 0.83:
			opened = true
			break
	need(opened and game.map_id == "bg_jjangpu" and game.ui.fade.color.r == 0.0,
		"the real demo fades in from black")
	await leave_demo()
	for _frame in 200:
		await physics_frame
		if game.startup_phase == 15 and game.ui.fade.color.a <= 0.51:
			break
	need(game.startup_phase == 15 and game.ui.selector.visible, "new game shows the actual picker")
	var kids := game.ui.selector.get_child(0).get_child(1) as GridContainer
	var choice := kids.get_child(0) as Button
	var other := kids.get_child(1) as Button
	var id := str(game.KIDS[0])
	var before_skin: String = game.player.actor_id
	var before: Image = await capture("picker-before")
	tap(choice.get_global_rect().get_center())
	for _frame in 18:
		await physics_frame
		if game.ui.selector_cover.color.a >= 0.21:
			break
	need(game.selection_pending and game.ui.selector.visible and game.startup_phase == 15 and
		game.ui.selector_cover.color.a > 0.0 and game.ui.selector_cover.color.a < 0.8,
		"the selection stays on screen under a progressively darker foreground cover")
	need(game.player.actor_id == before_skin and game.lookup("gamestart") == 15,
		"no field/player swap while the selection is partly visible")
	var middle: Image = await capture("picker-mid")
	if before != null and middle != null:
		var p := Vector2i(82, 104)
		var a := before.get_pixelv(p)
		var b := middle.get_pixelv(p)
		need(a.v > 0.11 and b.v < a.v and b.v > 0.02, "the rendered picker frame itself darkens")
	tap(other.get_global_rect().get_center())
	for _frame in 64:
		await physics_frame
		if game.startup_phase == 2:
			break
	need(game.startup_phase == 2 and game.player.actor_id == id and not game.ui.selector.visible,
		"the first choice wins and replaces the picker only after black")
	var covered: bool = game.ui.fade.color == Color.BLACK
	for _frame in 24:
		if game.vm.top_id == OPENING:
			break
		await physics_frame
		covered = covered and game.ui.fade.color == Color.BLACK
	need(game.vm.top_id == OPENING and game.vm.active() and covered,
		"the existing first event starts fully covered, without a visible staging pose")
	var swapped := await capture("new-field-covered")
	if swapped != null:
		need(rgb_max(swapped) < 0.01, "black frame separates picker and first scene")
	var appeared := false
	for _frame in 320:
		await physics_frame
		if game.ui.fade.color.a > 0.12 and game.ui.fade.color.a < 0.83:
			appeared = true
			break
	need(appeared and game.player.position.distance_to(Vector2(560, 2352)) < 2.0,
		"the original fade-in starts only after the child is on the actual opening mark")
	var player_hud: Vector2 = game._world_to_hud(game.player.position)
	need(Rect2(24, 22, 272, 196).has_point(player_hud) and game.player.visible,
		"the reveal frames the placed child rather than panning from the demo's staging camera")
	await capture("first-scene-appears")
	game.queue_free()
	await process_frame
	await process_frame

	var fixture := FileAccess.open(save, FileAccess.WRITE)
	fixture.store_string(JSON.stringify({"player_char": "summer_k", "mainprogress": "010200",
		"player_pos": [720, 1936], "current_map": "bg_jjangpu"}))
	fixture.close()
	game = Game.instantiate()
	root.add_child(game)
	await leave_demo()
	for _frame in 220:
		await physics_frame
		if game.startup_phase == 2:
			break
	need(game.startup_phase == 2 and not game.ui.selector.visible and game.player.actor_id == "summer_k",
		"the exact same demo exit resumes an existing save, not the character picker")
	need(game.player.position.is_equal_approx(Vector2(720, 1936)) and game.vm.top_id == "ev_gl_field_boot",
		"resume keeps the saved position and existing boot event")

	print("STARTUP_FADE checks=", checks, " failures=", failures)
	quit(0 if failures.is_empty() else 1)

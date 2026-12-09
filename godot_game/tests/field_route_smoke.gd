extends SceneTree
const Route := preload("res://runtime/field_route.gd")
const Game := preload("res://game.tscn")
var checks := 0
var failures: Array[String] = []
var game

func _initialize() -> void:
	call_deferred("run")

func need(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append(label)
		push_error(label)

func simulate(route: Route) -> void:
	for i in 2048:
		route.tick(16, 0)
		if route.done:
			break

func run() -> void:
	var walk := func(point: Vector2) -> bool:
		return Rect2(0, 0, 180, 140).has_point(point) and not Rect2(65, 0, 10, 95).has_point(point)
	var route := Route.new()
	route.setup(Vector2(30, 62), Vector2(130, 65), walk)
	need(not route.done and route.waypoints.is_empty(), "non-straight route waits on budgeted planner")
	route.tick(1, 0)
	need(route.visits == 1 and not route.done, "one-tick budget only visits one cell")
	simulate(route)
	need(route.found and route.waypoints.size() >= 3 and route.waypoints[-1] == Vector2(130, 65), "goes around wall to clicked pixel")
	var from := route.start
	for step in route.waypoints:
		need(Route.is_clear(from, step, walk), "route never cuts wall or corners")
		from = step
	route.setup(Vector2(30, 62), Vector2(68, 50), walk)
	simulate(route)
	need(route.found and walk.call(route.goal) and route.goal.distance_to(Vector2(68, 50)) <= 6.0, "blocked click snaps to a close walkable point")
	route.setup(Vector2(30, 62), Vector2(460, 660), walk)
	need(route.done and not route.found, "far outside clicks don't start an unbounded route")
	var split := func(point: Vector2) -> bool:
		return Rect2(0, 0, 160, 110).has_point(point) and not Rect2(66, 0, 10, 110).has_point(point)
	route.setup(Vector2(20, 40), Vector2(110, 40), split)
	simulate(route)
	need(route.done and not route.found, "full wall stays unwalkable with original automatic jump disabled")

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
	game.load_map("bg_jjangpu", Vector2(30, 62))
	var test_mask := Image.create(180, 140, false, Image.FORMAT_RGBA8)
	test_mask.fill(Color.WHITE)
	test_mask.fill_rect(Rect2i(65, 0, 10, 95), Color.BLACK)
	game.walk_mask = test_mask
	game.blockers.clear()
	game.blocked_zones.clear()
	game.player.position = Vector2(30, 62)
	var destination := Vector2(130, 65)
	var click := InputEventMouseButton.new()
	click.position = Vector2(game.world.transform * destination) * Vector2(320, 240) / Vector2(game.view.size)
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	game._unhandled_input(click)
	need(game.walk_target is Vector2 and game.walk_route != null, "real pointer events start the authored-field planner")
	var went_around := false
	var never_wall := true
	for _i in 850:
		game._field_move(1.0 / 60.0)
		went_around = went_around or game.player.position.y >= 95.0
		never_wall = never_wall and walk.call(game.player.position)
		if game.walk_target == null:
			break
	need(went_around and never_wall and game.player.position.distance_to(destination) < 0.2, "actual player steps around wall to touch target without clipping")
	game._set_walk_target(Vector2(30, 62))
	var button := InputEventJoypadButton.new()
	button.button_index = JOY_BUTTON_B
	button.pressed = true
	game._unhandled_input(button)
	need(game.walk_target is Vector2 and is_zero_approx(game.player.ground_jump), "field input has no direct jump action")
	print("FIELD_ROUTE checks=", checks, " failures=", failures)
	game.queue_free()
	await process_frame
	await process_frame
	quit(0 if failures.is_empty() else 1)

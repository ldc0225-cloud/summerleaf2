extends SceneTree

const Game := preload("res://game.tscn")
var game
var checks := 0
var failures: Array[String] = []

func _initialize() -> void:
	call_deferred("run")

func need(value: bool, name: String) -> void:
	checks += 1
	if not value:
		failures.append(name)
		push_error(name)

func click(at: Vector2) -> void:
	for pressed in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = at
		event.global_position = event.position
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = pressed
		root.push_input(event, true)

func reset(at: Vector2) -> void:
	game._clear_walk_route()
	game._clear_ground_feedback()
	game._ground_player_at(at)
	game.player.previous = at
	game.player.manual_running = false
	game.camera_pos = at
	game._project_world()

func run() -> void:
	create_timer(10.0).timeout.connect(func(): quit(1))
	if not OS.get_environment("JJANG_GODOT_TEST_SAVE").get_file().begins_with("jjang-smoke-"):
		quit(3)
		return
	game = Game.instantiate()
	root.add_child(game)
	game.set_physics_process(false)
	game.startup_phase = 2
	game.vm.abort()
	game.session["gamestart"] = 2
	game.session["field_boot_ready"] = 1
	game.save_data["progress_flower1_1"] = 1009
	var start := Vector2(880, 2304)
	need(game.load_map("bg_jjangpu", start), "load real daycare map")
	game.ui.set_fade(0.0, 0.0)
	game._sync_field_hints()
	var save: Dictionary = game.save_data.duplicate(true)
	await process_frame
	# Isolate terrain collision from unrelated quest/NPC conditions while
	# keeping the real scene and actual mouse-to-HUD projection.
	game.world_map = {}
	game.blockers.clear()
	game.blocked_zones.clear()
	game.field_npcs.clear()
	var mask := Image.create_empty(game.walk_mask.get_width(), game.walk_mask.get_height(), false, Image.FORMAT_RGBA8)
	mask.fill(Color.WHITE)
	game.walk_mask = mask
	var goal := start + Vector2(60, 12)
	reset(start)
	click(game._world_to_hud(goal))
	need(game.walk_route != null and not game.direct_run, "first click requests the normal walking route")
	need(game.ground_marker.visible and game.ground_marker_allowed and game.ground_marker_point.distance_to(goal) < 0.5, "green marker appears at clicked point")
	game._follow_walk_route(1.0 / 60.0)
	var walk_speed: float = game.player.position.distance_to(start)
	click(game._world_to_hud(goal))
	need(game.direct_run and game.walk_route == null, "quick second click skips A* and runs")
	var from: Vector2 = game.player.position
	game._follow_walk_route(1.0 / 60.0)
	game.player.update_actor(1.0 / 60.0)
	need(game.player.position.distance_to(from) > walk_speed * 1.7 and game.player.anim_name == "run", "running moves faster with run pose")
	need((game.player.position - start).normalized().dot((goal - start).normalized()) > 0.999, "sprint is a straight line")
	for _i in 40:
		game._follow_walk_route(1.0 / 60.0)
	need(game.player.position.distance_to(goal) < 0.5 and not game.direct_run and game.walk_target == null, "sprint arrives without overshoot and stops")

	reset(start)
	click(game._world_to_hud(goal))
	game.last_ground_press -= 501
	click(game._world_to_hud(goal))
	need(not game.direct_run, "late second click keeps walking")
	click(game._world_to_hud(goal + Vector2(25, 0)))
	need(not game.direct_run, "quick taps far apart do not sprint")

	reset(start)
	mask.fill_rect(Rect2i(910, 2280, 1, 100), Color.BLACK)
	click(game._world_to_hud(goal))
	click(game._world_to_hud(goal))
	for _i in 30:
		game._follow_walk_route(1.0 / 60.0)
	need(game.player.position.x < 910.0 and game.player.position.x > 906.0 and not game.direct_run, "sprint stops at narrow masked wall instead of crossing or routing around it")
	reset(start)
	var blocked := Vector2(915, 2304)
	mask.fill_rect(Rect2i(911, 2299, 12, 12), Color.BLACK)
	click(game._world_to_hud(blocked))
	need(game.ground_marker.visible and not game.ground_marker_allowed and not game.direct_run, "blocked target shows red marker, not a sprint")
	need(game.walk_target is Vector2 and game.walk_target.distance_to(blocked) > 0.5, "normal near-target snapping is preserved")
	click(game._world_to_hud(blocked))
	need(not game.direct_run, "two blocked taps cannot trigger a sprint")

	# The marker follows terrain coordinates even after camera and projection
	# change; its lifetime does not depend on FPS.
	var p: Vector2 = game.ground_marker_point
	var issued: int = game.ground_marker_ms
	game.camera_pos += Vector2(17, 10)
	game.shear = 80.0
	game.tilt = 0.6
	game._project_world()
	game._update_ground_marker(issued + 50)
	need(game.ground_marker.position == game._world_to_hud(p).round(), "marker stays at world point under tilt, shear, camera movement")
	var shot := OS.get_environment("JJANG_GROUND_MARK_SHOT")
	if not shot.is_empty():
		await process_frame
		await RenderingServer.frame_post_draw
		need(root.get_texture().get_image().save_png(shot + "-blocked.png") == OK, "renders red blocked marker")
	game._update_ground_marker(issued + 200)
	need(not game.ground_marker.visible, "marker blinks off at 200ms")
	game._update_ground_marker(issued + 400)
	need(game.ground_marker.visible, "marker blinks back on")
	game._update_ground_marker(issued + 1000)
	need(not game.ground_marker.visible and game.ground_marker_ms == -1, "marker expires after one second")
	reset(start)
	click(game._world_to_hud(start + Vector2(14, 0)))
	if not shot.is_empty():
		await process_frame
		await RenderingServer.frame_post_draw
		need(root.get_texture().get_image().save_png(shot + "-allowed.png") == OK, "renders green walkable marker")
	need(game.load_map("bg_jjangpu", start) and not game.ground_marker.visible and game.last_ground_press == -1 and not game.direct_run, "scene loading clears the marker and tap history")
	need(game.save_data == save, "pointer feedback doesn't modify the save")
	print("GROUND_TAP checks=%d failures=%s" % [checks, failures])
	game.queue_free()
	await process_frame
	quit(0 if failures.is_empty() else 1)

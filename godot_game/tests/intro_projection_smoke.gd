extends SceneTree
## Run the unmodified school-arrival event up to its actual title overlay.
const Game := preload("res://game.tscn")
const EVENT := "ev_gl_post_demo_mainprogress_sample"

func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	var game = Game.instantiate()
	root.add_child(game)
	game.set_physics_process(false)
	if game.vm.top_id != EVENT:
		quit(2)
		return
	game.startup_phase = 2
	game.ui.set_fade(0.0, 0.0)
	game.save_data["player_char"] = "summer_k"
	if game.map_id != "bg_jjangpu":
		quit(2)
		return
	var default_tile: float = game.world.transform.x.x * 32.0 * 640.0 / game.view.size.x
	var title := false
	var mom := false
	var locked_during_exit := false
	for _frame in 6000:
		if game.vm.prompt in ["choice", "talk"]:
			game.ui.yes.pressed.emit()
		game._physics_process(1.0 / 60.0)
		if game.vm.top_id != EVENT:
			break
		var family: Array = game.actor_list("player_parent")
		mom = mom or not family.is_empty()
		if not family.is_empty() and not game.player.visible and family[0].position.y > 2150.0:
			locked_during_exit = locked_during_exit or (game.camera_target.is_empty() and game.camera_fixed.distance_to(Vector2(560, 2112)) < 80.0)
		if game.ui.overlay_active("TITLE"):
			title = true
			break
	var xf: Transform2D = game.world.transform
	var sky_sprites: Array = game.actor_list("sky_clean")
	var sky_visible := false
	if not sky_sprites.is_empty():
		var sky = sky_sprites[0]
		var sky_bottom: Vector2 = xf * sky.position
		sky_visible = sky.visible and sky.visual.self_modulate.a > 0.0 and sky_bottom.y > 80.0
	var failures: Array[String] = []
	var old := OS.get_environment("JJANG_INTRO_OLD_BASELINE") == "1"
	var wide_tile: float = xf.x.x * 32.0 * 640.0 / game.view.size.x
	if not title or not mom:
		failures.append("authored dialogue, departure and title did not play")
	if not is_equal_approx(default_tile, 64.0) or not is_equal_approx(wide_tile, 32.0):
		failures.append("physical 640px default/wide scale")
	if not old and not locked_during_exit:
		failures.append("lock_here keeps camera on last point")
	if old:
		if sky_visible or absf(game.tilt - 0.765328) > 0.001:
			failures.append("shipped baseline does not reproduce the title complaint")
	elif game.tilt > 0.125 or not sky_visible or absf(xf.origin.y - 173.0) >= 1.0:
		failures.append("original strong tilt reveals the authored sky")
	var out := OS.get_environment("JJANG_INTRO_SCREENSHOT")
	var blue_share := 0.0
	if not out.is_empty() and title:
		await create_timer(1.1).timeout
		await RenderingServer.frame_post_draw
		var image: Image = game.view.get_texture().get_image()
		if not is_instance_valid(image):
			push_error("The selected Godot display driver does not support framebuffer reads.")
			quit(3)
			return
		for y in range(20, 90, 5):
			for x in range(20, 620, 10):
				var px := image.get_pixel(x, y)
				if px.b > px.r + 0.14 and px.b > 0.55:
					blue_share += 1.0 / 840.0
		if not old and blue_share < 0.5:
			failures.append("rendered pixels did not show the blue sky band")
		if old and blue_share > 0.05:
			failures.append("shipped baseline unexpectedly shows a sky band")
		if image.save_png(out) != OK:
			failures.append("unable to capture viewport")
		var screen: Image = root.get_texture().get_image()
		screen.save_png(out.get_basename() + "-title.png")
	print("INTRO_PROJECTION title=", title, " sky=", sky_visible, " blue=", snappedf(blue_share, 0.001),
		" cam=", game.camera_pos, " tilt=", game.tilt, " map_top=", xf.origin.y,
		" px_32_at_2x_1x=", [default_tile, wide_tile], " lock=", locked_during_exit, " failures=", failures)
	game.queue_free()
	await process_frame
	quit(0 if failures.is_empty() else 1)

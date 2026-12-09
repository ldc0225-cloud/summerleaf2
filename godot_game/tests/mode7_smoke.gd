extends SceneTree
const Camera := preload("res://runtime/mode7_camera.gd")
const Road := preload("res://runtime/race_road.gd")
const Drive := preload("res://runtime/race_drive.gd")
const RaceView := preload("res://runtime/race_view.gd")
const Legacy := preload("res://runtime/legacy_data.gd")
const PathRules := preload("res://runtime/race_path.gd")
var checks := 0
var failures: Array[String] = []

func _initialize() -> void:
	call_deferred("run")

func need(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append(label)
		push_error(label)

func near_pixel(color: Color, expected: Color) -> bool:
	return absf(color.r - expected.r) <= 0.008 and absf(color.g - expected.g) <= 0.008 and absf(color.b - expected.b) <= 0.008

func run() -> void:
	var lens := Camera.new()
	lens.setup(Vector2i(320, 240), Vector2(24, 172), 0.0)
	need(lens.horizon == 72.0 and lens.player_pixel == Vector2(112, 190), "matches original authored frame at 320x240")
	need(absf(lens.depth_mul - 328.888888888889) < 0.000001, "depth pivot matches Pygame reference")
	var player := lens.project(Vector2(224, 172))
	need(Vector2(player.x, player.y).is_equal_approx(lens.player_pixel) and is_equal_approx(player.z, 1.0), "player remains pinned at original feet and unit scale")
	var projected_rival := lens.project(Vector2(524, 220), 7.0)
	need(absf(projected_rival.x - 142.06984) < 0.001 and absf(projected_rival.y - 98.4) < 0.001 and absf(projected_rival.z - 0.4) < 0.001, "reference rival transforms correctly with height and scale")
	need(lens.project(Vector2(0, 100)).z == 0.0, "rejects points behind camera")
	for heading in [0.0, -1.1, 2.1]:
		lens.setup(Vector2i(320, 240), Vector2(876, 411), heading)
		for screen in [Vector2(60, 100), Vector2(210, 162), Vector2(305, 225)]:
			var hit := lens.project(lens.screen_to_world(screen))
			need(Vector2(hit.x, hit.y).distance_to(screen) < 0.0005, "ground inverse matches sprite foot across turns")
	var strip := Image.create(220, 170, false, Image.FORMAT_RGBA8)
	strip.fill(Color.BLACK)
	var strip_texture := ImageTexture.create_from_image(strip)
	var path_line := PathRules.new()
	path_line.build([[20, 80], [200, 80]], false)
	var painted := Road.bake(strip_texture, path_line, {"road_draw_enabled": true, "lane_width": 24.0}).get_image()
	for lane in 3:
		need(near_pixel(painted.get_pixel(124, 80 + 24 * (lane - 1)), Road.LANES[lane]), "road paints original lane color and offset")
	need(near_pixel(painted.get_pixel(124, 42), Color8(40, 40, 46)), "road border is drawn behind lanes")
	need(near_pixel(strip_texture.get_image().get_pixel(124, 80), Color.BLACK), "road does not modify original art")
	if not OS.get_environment("JJANG_MODE7_SCREENSHOT").is_empty():
		var offscreen := SubViewport.new()
		offscreen.size = Vector2i(320, 240)
		offscreen.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		root.add_child(offscreen)
		var ground := ColorRect.new()
		ground.size = Vector2(320, 240)
		offscreen.add_child(ground)
		var tile := Image.create(512, 256, false, Image.FORMAT_RGBA8)
		tile.fill(Color.RED)
		tile.fill_rect(Rect2i(0, 100, 512, 156), Color.LIME_GREEN)
		lens.setup(Vector2i(320, 240), Vector2(24, 172), 0.0)
		ground.material = lens.material_for(ImageTexture.create_from_image(tile))
		await process_frame
		await RenderingServer.frame_post_draw
		var image := offscreen.get_texture().get_image()
		need(near_pixel(image.get_pixel(10, 50), lens.sky), "GPU draws sky above horizon")
		need(near_pixel(image.get_pixel(112, 190), Color.LIME_GREEN), "GPU samples same world texel as player projection")
		need(near_pixel(image.get_pixel(112, 79), lens.outside), "GPU fills outside track art")
		var data := Legacy.new()
		need(data.boot(OS.get_cmdline_user_args().has("--source-tree")), "loads actual circuit art")
		var row: Dictionary = data.maps["bg_circurt01"]
		var path := PathRules.new()
		path.build(row["racing"]["path"])
		ground.hide()
		var lead := Drive.new()
		var rival := Drive.new()
		lead.setup(path, row["racing"], path.length * 0.19, 0, 1)
		rival.setup(path, row["racing"], lead.s + 48.0, -1, 1)
		var riders: Array[Drive] = [lead, rival]
		var camera_view := RaceView.new()
		offscreen.add_child(camera_view)
		need(camera_view.setup(data, row["racing"], path, data.texture("images/bg/" + row["bg_img"]), riders, ["summer_k", "dani_k"]),
			"racing view binds authored art and actual rider state")
		need(camera_view.art["front"].size() == 8 and not camera_view.bodies[0]["frames"].is_empty(), "loads original inchworm and rider frames")
		await process_frame
		await RenderingServer.frame_post_draw
		need(offscreen.get_texture().get_image().save_png(OS.get_environment("JJANG_MODE7_SCREENSHOT")) == OK, "renders authored circuit through GPU ground shader")
		offscreen.queue_free()
	print("MODE7 checks=", checks, " failures=", failures)
	quit(0 if failures.is_empty() else 1)

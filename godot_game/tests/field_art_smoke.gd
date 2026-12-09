extends SceneTree

const Game := preload("res://game.tscn")
const FieldArt := preload("res://runtime/field_art.gd")
const Legacy := preload("res://runtime/legacy_data.gd")
const RaceView := preload("res://runtime/race_view.gd")
const Drive := preload("res://runtime/race_drive.gd")
const Track := preload("res://runtime/race_path.gd")
var checks := 0
var failures: Array[String] = []

func _initialize() -> void:
	call_deferred("run")

func need(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures.append(message)
		push_error(message)

func run() -> void:
	var example := {"wall_angle": -270.0, "sprite_tilt": 0.0}
	need(FieldArt.is_wall(example) and FieldArt.wall_angle(example) == 90.0 and FieldArt.is_wall({"wall_3d":"yes"}), "authored angle and forced wall modes")
	var height := Vector2(48, 70)
	need(FieldArt.occludes(Vector2(115,110), 0, 0.0, height, Vector2(115,105), 0), "object fades when same-layer player is behind it")
	need(not FieldArt.occludes(Vector2(115,110), 0, 0.0, height, Vector2(148,105), 0)
		and not FieldArt.occludes(Vector2(115,110), 0, 0.0, height, Vector2(115,122), 0),
		"edges and front side retain full opacity")
	need(FieldArt.wall_span(Vector2.ZERO, Vector2.RIGHT, Vector2(-10, 0), Vector2(40, 6), 8.0).is_equal_approx(Vector2(0.45, 1.0)),
		"wall with concealed center clips its bitmap rather than vanishing")
	var level: Dictionary = {"on":true, "strength":0.9778}
	need(is_equal_approx(FieldArt.tilt_target(level), 0.11998) and FieldArt.tilt_target({"on":true}) == 0.5, "Pygame strength and configured fallback")

	var game = Game.instantiate()
	root.add_child(game)
	game.set_physics_process(false)
	game.startup_phase = 2
	game.vm.abort()
	game.ui.set_fade(0, 0)
	need(game.load_map("bg_jjangpu_inside", Vector2(465, 395)), "loads original interior and wall sprites")
	var wall = null
	if wall == null:
		for actor in game.actor_nodes:
			if actor.actor_id == "jjangpu_inside_window":
				wall = actor
				break
	need(wall != null and wall.sprite_wall and wall.sprite_wall_angle == 90.0 and wall.visual.texture != null, "interior uses authored window angle and art")
	need(game.shear_reverse and float(game.world.transform.y.x) > 0.0, "original interior reverses horizontal shear")
	game.set_perspective({"on":true, "strength":0.5, "duration_sec":0.4}, "TILT")
	game._update_camera(0.2)
	need(is_equal_approx(float(game.tilt), 0.775), "tilt transition is half complete at half the authored duration")
	game._update_camera(0.2)
	need(is_equal_approx(float(game.tilt), 0.55) and game.shear_reverse, "tilt completes without losing map shear direction")
	need(game.world.transform.origin.y + game.world.transform.y.y * game.bg.texture.get_height() >= game.view.size.y - 0.001,
		"tilted interior anchors the lower edge instead of exposing a gap below the floor")
	game.set_perspective({"on":true,"strength":0.5,"duration_sec":0.0,"reverse_tilt":false}, "TILT")
	game._project_world()
	need(not game.shear_reverse and game.world.transform.y.x < 0, "event may explicitly reverse the map's shear")
	if wall != null:
		var base: Vector2 = game.world.transform.basis_xform(wall.visual.transform.x)
		var vertical: Vector2 = game.world.transform.basis_xform(wall.visual.transform.y)
		need(base.y > 0.3 and absf(vertical.x) < 0.001 and is_equal_approx(vertical.y, 1.0), "window feet follow authored ground angle while the image rises screen-upright")
	var flattened = game.actor_list("jjangpu_inside_furniture2")[0]
	var folded: Vector2 = game.world.transform.basis_xform(flattened.visual.transform.y)
	need(is_equal_approx(folded.y, 0.55), "sprite_tilt=0 follows floor tilt instead of standing upright")

	need(game.load_map("bg_jjangpu", Vector2(700, 1190)), "loads original town backdrop metadata")
	var backdrop = null
	for actor in game.field_art_watch:
		if actor.backdrop_tilt_only:
			backdrop = actor
			break
	need(backdrop != null and backdrop.visual.self_modulate.a == 0.0, "real tilt-only backdrop does not leak into flat gameplay")
	game.set_perspective({"on":true, "factor":0.5,"duration_sec":0.0}, "TILT")
	game._project_world()
	need(backdrop != null and backdrop.visual.self_modulate.a > 0.0 and backdrop.visual.z_index < 0, "tilted backdrop draws behind the field at its authored layer")
	var spec: Dictionary = game.data.objects["jjangpu2_house"].duplicate()
	spec["can_hide_player"] = true
	var roof = game._spawn("jjangpu2_house","verify_occluder",Vector2(680, 1450),spec,true)
	game.player.position = Vector2(680, 1435)
	game._project_world()
	need(roof.visual.texture != null and is_equal_approx(float(roof.visual.self_modulate.a), FieldArt.HIDE_ALPHA), "occlusion only modulates foreground house art")
	game.player.position = Vector2(680, 1465)
	game._project_world()
	need(roof.visual.self_modulate.a == 1.0 and roof.visible, "house restores opacity without altering gameplay visibility")

	var data := Legacy.new()
	need(data.boot(OS.get_cmdline_user_args().has("--source-tree")), "loads circuit assets for Mode7")
	var course: Dictionary = data.maps["bg_circurt01"]
	var cfg: Dictionary = data.racing_config("bg_circurt01")
	var route := Track.new()
	route.build(cfg["path"])
	var driver := Drive.new()
	var raw := data.texture("images/bg/" + str(course["bg_img"]))
	driver.setup(route, cfg, 0, 0, 1)
	var race := RaceView.new()
	var raster := SubViewport.new()
	raster.size = Vector2i(320, 240)
	raster.disable_3d = true
	raster.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(raster)
	raster.add_child(race)
	need(race.setup(data, cfg, route, raw, [driver], ["summer_k"], null, course), "course passes through to race view")
	var count := 0
	for row in race.course_art:
		if row["wall"]:
			count += 1
	need(race.course_art.size() == course["objects"].size() and count >= 10, "all 55 authored circuit props and angled mountains load")
	var mountain: Dictionary
	for row in race.course_art:
		if row["wall"]:
			mountain = row
			break
	var feet: Vector2 = mountain["at"]
	race.camera.setup(Vector2i(320,240), feet - Vector2(420,60), 0.0)
	race.camera.update_material(race.ground_material)
	race.queue_redraw()
	var order: Array[Dictionary] = []
	race._queue_prop(mountain, order)
	need(order.size() == 1 and order[0].has("span"), "mountain visibility comes from the full projected wall span")

	var out := OS.get_environment("JJANG_FIELD_ART_SCREENSHOT_DIR")
	if not out.is_empty():
		game.load_map("bg_jjangpu_inside", Vector2(465,395))
		game.set_perspective({"on":true,"factor":0.55,"duration_sec":0}, "TILT")
		game._update_camera(0.01)
		await process_frame
		await RenderingServer.frame_post_draw
		var image: Image = game.view.get_texture().get_image()
		var mode7: Image = raster.get_texture().get_image()
		need(image != null and image.save_png(out.path_join("inside-wall-tilt.png")) == OK, "renders real interior")
		need(mode7 != null and mode7.save_png(out.path_join("course-wall-tilt.png")) == OK, "renders real course walls and trees")
	raster.queue_free()
	game.queue_free()
	await process_frame
	print("FIELD_ART checks=", checks, " failures=", failures)
	quit(0 if failures.is_empty() else 1)

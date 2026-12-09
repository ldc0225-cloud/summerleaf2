extends SceneTree

const Game := preload("res://game.tscn")
const Actor := preload("res://runtime/actor.gd")
const FieldArt := preload("res://runtime/field_art.gd")
var game
var failures: Array[String] = []
var checks := 0

func _initialize() -> void:
	call_deferred("run")

func need(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append(label)
		push_error(label)

func swatch(group: Node2D, id: String, y: float, height: float, color: Color) -> Actor:
	var a := Actor.new()
	a.setup(id, id, Vector2(32, y), {"height": height}, game.data, true, null)
	group.add_child(a)
	var img := Image.create(16, 32, false, Image.FORMAT_RGB8)
	img.fill(color)
	a.visual.texture = ImageTexture.create_from_image(img)
	a.visual.centered = false
	a.visual.offset = Vector2(-8, -18)
	return a

func sample(viewport: SubViewport) -> Color:
	await process_frame
	await RenderingServer.frame_post_draw
	return viewport.get_texture().get_image().get_pixel(32, 25)

func test_render() -> void:
	var viewport := SubViewport.new()
	viewport.size = Vector2i(64, 64)
	viewport.disable_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var group := Node2D.new()
	group.y_sort_enabled = true
	viewport.add_child(group)
	var lifted := swatch(group, "jjangpu2_bench1-2", 40, 12, Color.RED)
	var behind := swatch(group, "jjangpu2_bench2-3", 34, 0, Color.BLUE)
	var before := lifted.visual.global_transform
	var c := await sample(viewport)
	need(c.r > 0.9 and c.b < 0.1, "rendered: default ground sort leaves red in front at greater world Y")
	lifted.set_sort_mode("visual")
	c = await sample(viewport)
	need(c.b > 0.9 and c.r < 0.1, "rendered: the same red bitmap goes behind blue when sorted by Y minus height")
	need(lifted.visual.global_transform.is_equal_approx(before), "the sort toggle did not move the red art")
	lifted.z_index = 1
	c = await sample(viewport)
	need(c.r > 0.9 and c.b < 0.1, "rendered: explicit z layer still takes precedence over the new Y key")
	lifted.z_index = 0
	lifted.set_sort_mode("ground")
	c = await sample(viewport)
	need(c.r > 0.9 and c.b < 0.1, "rendered: switching back restores the sort order")
	behind.hide()
	viewport.queue_free()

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
	for map in ["bg_jjangpu", "bg_jjangpu_test"]:
		need(game.load_map(map, Vector2(525, 2140)), "loads actual authored world " + map)
		for id in ["jjangpu2_bench1-2", "jjangpu2_bench3-4"]:
			var bench: Variant = game.actor_list(id)[0]
			var foot: Vector2 = bench.position
			need(bench.y_sort_enabled and bench.sort_pivot.position == Vector2(0, -10),
				id + " uses original visual mode and 10px rise")
			need(bench.z_index == -1 and bench.visual.texture != null, "original art and z layer are preserved")
			var previous: Transform2D = bench.visual.global_transform
			bench.set_sort_mode("ground")
			need(bench.visual.global_transform.is_equal_approx(previous), "the switch only changes order, not pixels")
			bench.set_sort_mode("visual")
			bench.set_projection(0.33, 0.54)
			var art_transform: Transform2D = bench.transform.affine_inverse() * (game.props.global_transform.affine_inverse() * bench.visual.global_transform)
			var expected: Vector2 = FieldArt.visual_lift(10.0, 0.54, 0.33)
			need(art_transform.origin.is_equal_approx(expected), "tilt/shear still use the original art transform")
			bench.ground_jump = 7.0
			bench.refresh_height()
			need(bench.sort_pivot.position.y == -10.0 and bench.position == foot, "transient hop lift does not change sort or feet")
			bench.ground_jump = 0.0
			game.tune({"target": id, "height": 13.0, "ysort": "height_bottom"})
			need(bench.sort_pivot.position.y == -13.0 and bench.position == foot, "TUNE supports the legacy sort aliases")
			game.place({"target": id, "height": 10.0, "ysort": "ground"})
			need(not bench.y_sort_enabled and bench.sort_pivot.position.y == 0.0, "PLACE can restore ground sorting")
		var other: Variant = game.actor_list("jjangpu2_bench2-3")[0]
		need(not other.y_sort_enabled and other.sort_pivot == null and other.height_offset == 10.0,
			"unchanged ground-height prop needs no sort node")
	# A saved PLACE value beats the map default; an old save without the
	# new field still uses the order assigned by the existing map.
	game.place({"target": "jjangpu2_bench1-2", "height": 12.0, "ysort": "ground", "persist": true})
	game.load_map("bg_jjangpu_test", Vector2(525, 2140))
	var restored: Variant = game.actor_list("jjangpu2_bench1-2")[0]
	need(not restored.y_sort_enabled and restored.height_offset == 12.0, "persistent PLACE sort survives a map reload")
	game.save_data["placed_by_map"]["bg_jjangpu_test"][restored.instance_key].erase("ysort")
	game.load_map("bg_jjangpu_test", Vector2(525, 2140))
	restored = game.actor_list("jjangpu2_bench1-2")[0]
	need(restored.y_sort_enabled and restored.sort_pivot.position.y == -12.0, "old save without ysort still honors the original bench mode")
	if DisplayServer.get_name() != "headless":
		await test_render()
	print("VISUAL_SORT checks=", checks, " failures=", failures)
	quit(0 if failures.is_empty() else 1)

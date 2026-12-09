extends SceneTree
const Clouds := preload("res://runtime/cloud_shadows.gd")
const Legacy := preload("res://runtime/legacy_data.gd")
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
	var data := Legacy.new()
	need(data.boot(OS.get_cmdline_user_args().has("--source-tree")), "loads original assets")
	var clouds := Clouds.new()
	root.add_child(clouds)
	clouds.setup(data)
	clouds.rng.seed = 100042
	need(not clouds.enabled and clouds.source_textures.size() == 3, "three source masks start disabled")
	clouds.configure({"on":true,"dir":"NW","speed":18.0,"freq":2.0,"grid_cell":160,"grid_max":100,"alpha":30,"soften":0})
	var view := Rect2(800, 850, 320, 240)
	var map := Vector2(1800, 1700)
	clouds.tick(0, view, map)
	need(clouds.enabled and clouds.shadows.size() > 3 and clouds.shadows.size() <= 100, "initial seed picks multiple random world cells")
	need(clouds.shade == Color(0, 0, 0, 30.0 / 255.0), "colors the original alpha mask black")
	var before: Vector2 = clouds.shadows[0]["at"]
	var count := clouds.shadows.size()
	clouds.tick(0.25, view, map)
	need(clouds.shadows[0]["at"].is_equal_approx(before + Vector2(-1, -1).normalized() * 4.5), "authored wind moves shadows in world space")
	var after: Vector2 = clouds.shadows[0]["at"]
	var panned := Rect2(view.position + Vector2(150, 40), view.size + Vector2(100, 100))
	clouds.tick(0.0, panned, map)
	need(clouds.shadows[0]["at"] == after, "moving the camera does not drag existing shadows")
	clouds.tick(0.25, view, map)
	need(clouds.shadows.size() == count + 1 and not view.has_point(clouds.shadows.back()["at"]), "stream spawns just outside view")
	clouds.configure({"on":"false"})
	need(not clouds.enabled and clouds.shadows.is_empty() and not clouds.visible, "authored false clears leftover silhouettes")
	clouds.configure({"on":true, "direction":"SW","speed":"0","frequency":"0","grid_cell":40,"grid_max":8,"scale_min":1,"scale_max":1})
	clouds.tick(0, view, map)
	need(clouds.wind == Vector2(-1,1).normalized() and clouds.shadows.size() == 8, "honors author direction aliases and grid cap")
	before = clouds.shadows[0]["at"]
	clouds.tick(0.25, view, map)
	need(clouds.shadows[0]["at"] == before and clouds.shadows.size() == 8, "zero speed and frequency do not move or continually spawn")

	var shot := OS.get_environment("JJANG_CLOUD_SCREENSHOT")
	if not shot.is_empty():
		var sub := SubViewport.new()
		sub.size = Vector2i(320, 240)
		sub.disable_3d = true
		sub.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		root.add_child(sub)
		clouds.reparent(sub, false)
		var base := ColorRect.new()
		base.color = Color(0.8, 0.65, 0.5, 1.0)
		base.size = Vector2(320, 240)
		base.z_index = -1
		sub.add_child(base)
		clouds.configure({"on":true, "speed":0.0,"freq":0.0,"dir":"NW","soften":0.0})
		clouds.tick(0, Rect2(0, 0, 320, 240), Vector2(320, 240))
		clouds.shadows.assign([{"at":Vector2(160,120),"tex":0,"scale":1.0}])
		clouds.queue_redraw()
		await process_frame
		await RenderingServer.frame_post_draw
		var pixels := sub.get_texture().get_image()
		var uncovered := pixels.get_pixel(0, 0)
		var darkened := 0
		var brightened := 0
		for y in pixels.get_height():
			for x in pixels.get_width():
				var c := pixels.get_pixel(x, y)
				if c.r < uncovered.r - 0.02 and c.g < uncovered.g - 0.02 and c.b < uncovered.b - 0.02:
					darkened += 1
				if c.r > uncovered.r + 0.005 or c.g > uncovered.g + 0.005 or c.b > uncovered.b + 0.005:
					brightened += 1
		need(darkened > 500 and brightened == 0, "render darkens ground under original shape without any white cloud pixels")
		need(pixels.save_png(shot) == OK, "renders cloud shadow proof image")
		sub.queue_free()
	else:
		clouds.queue_free()
	print("CLOUD_SHADOWS checks=", checks, " failures=", failures)
	quit(0 if failures.is_empty() else 1)

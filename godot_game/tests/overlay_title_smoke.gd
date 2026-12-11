extends SceneTree
## Feed the actual event steps through the VM and measure their rendered titles.
const Game := preload("res://game.tscn")
var game
var failures: Array[String] = []
var checks := 0

func _initialize() -> void:
	call_deferred("run")

func check(condition: bool, name: String) -> void:
	checks += 1
	if not condition:
		failures.append(name)

func authored(event: String, id: String, action := "show") -> Dictionary:
	for step: Dictionary in game.data.event(event).get("steps", []):
		if step.get("type") == "OVERLAY_UI" and step.get("overlay_id") == id and step.get("action", "show") == action:
			return step
	check(false, "missing authored step " + event + "/" + id)
	return {}

func row(id: String) -> Dictionary:
	return game.ui.overlays.get(id, {})

func advance(id: String, seconds: float) -> void:
	var tween: Tween = row(id).get("tween")
	if tween != null and tween.is_valid():
		tween.pause()
		tween.custom_step(seconds)

func show(step: Dictionary) -> Node2D:
	game.vm.perform(step, {})
	return row(str(step["overlay_id"]))["node"]

func count_pixels(image: Image, rect: Rect2i, color: Color) -> int:
	var seen := 0
	for y in range(rect.position.y, rect.end.y):
		for x in range(rect.position.x, rect.end.x):
			var pixel := image.get_pixel(x, y)
			if color.is_equal_approx(pixel):
				seen += 1
	return seen

func run() -> void:
	game = Game.instantiate()
	root.add_child(game)
	game.set_physics_process(false)
	game.startup_phase = 2
	game.vm.abort()
	game.ui.set_fade(0.0, 0.0)
	game.ui.clear_overlays()
	if OS.get_environment("JJANG_GODOT_REQUIRE_PACK") == "1":
		check(game.data.root == "res://content", "loaded staged game")
	check(not game.data.overlay_profiles.is_empty(), "source/packed profile loaded")
	var base := "ev_baseball_enter"
	var upper := show(authored(base, "BB_TITLE_1"))
	var lower := show(authored(base, "BB_TITLE_2"))
	var upper_rest: Vector2 = row("BB_TITLE_1")["rest"]
	var lower_rest: Vector2 = row("BB_TITLE_2")["rest"]
	check(upper.font_size == 64 and lower.font_size == 64 and upper.font == lower.font, "both 64px with shared typeface cache")
	check(upper.lines[0] == "아빠와 함께" and lower.lines[0] == "야구 하자!", "authored Korean text")
	check(upper.fill == Color8(100, 255, 100) and upper.outline == Color8(40, 20, 0) and upper.edge == 1, "actual editor logo colors")
	check(upper.font is FontFile and upper.font.antialiasing == TextServer.FONT_ANTIALIASING_NONE and upper.font.has_char(0xC544), "pixel typeface includes Korean")
	check(upper.position.x + upper.extent.x < 0 and upper.position.y == upper_rest.y and upper.modulate.a == 1.0, "fully opaque slide from off-screen")
	check(absf(upper_rest.x + upper.extent.x * 0.5 - 160) <= 1.0 and absf(lower_rest.y + lower.extent.y * 0.5 - 150) <= 1.0, "true centered boxes with y offsets")
	advance("BB_TITLE_1", 0.4)
	check(absf(upper.position.x - (upper_rest.x + row("BB_TITLE_1")["offset"].x * 0.5)) <= 0.01 and upper.modulate.a == 1.0, "linear solid entry")
	advance("BB_TITLE_1", 0.41)
	advance("BB_TITLE_2", 0.81)
	check(upper.position == upper_rest and lower.position == lower_rest, "both titles come to rest")
	advance("BB_TITLE_1", 10)
	check(game.ui.overlay_active("BB_TITLE_1") and upper.position == upper_rest, "infinite hold")
	var screenshot := OS.get_environment("JJANG_OVERLAY_SCREENSHOT")
	if not screenshot.is_empty():
		await process_frame
		await RenderingServer.frame_post_draw
		var pixels := root.get_texture().get_image()
		check(pixels != null and pixels.get_size() == Vector2i(640, 480), "actual 640x480 frame")
		if pixels != null and pixels.get_size() == Vector2i(640, 480):
			check(count_pixels(pixels, Rect2i(170, 160, 300, 50), Color8(100, 255, 100)) > 750, "upper title pixels")
			check(count_pixels(pixels, Rect2i(170, 280, 300, 50), Color8(100, 255, 100)) > 750, "lower title pixels")
			check(count_pixels(pixels, Rect2i(32, 135, 570, 237), Color8(40, 20, 0)) > 150, "drawn dark outline")
			check(pixels.save_png(screenshot) == OK, "captured baseball titles")
	game.vm.perform(authored(base, "BB_TITLE_1", "remove"), {})
	advance("BB_TITLE_1", 0.25)
	check(upper.position.x > upper_rest.x and upper.modulate.a == 1.0 and game.ui.overlay_active("BB_TITLE_1"), "explicit exit slides right until gone")
	advance("BB_TITLE_1", 0.26)
	check(not game.ui.overlay_active("BB_TITLE_1") and game.ui.overlay_active("BB_TITLE_2"), "only named title removed")
	game.ui.clear_overlays()
	# Fishing now has its own setup UI; the old "test fishing" title is retired.
	var fishing_step := false
	var abandoned_title := false
	for step: Dictionary in game.data.event("ev_jjangpu_fishing").get("steps", []):
		fishing_step = fishing_step or (step.get("cmd") == "start_fishing" and step.get("standalone", false))
		abandoned_title = abandoned_title or step.get("overlay_id") == "FISHING_TITLE"
	check(fishing_step and not abandoned_title, "fishing setup replaces the legacy title")
	var demo := show(authored("ev_gl_demo_02", "TITLE"))
	check(demo.font_size == 50 and demo.modulate.a == 0.0, "intro title starts hidden")
	advance("TITLE", 0.9)
	check(demo.modulate.a == 0.0, "authored delay")
	advance("TITLE", 0.85)
	check(absf(demo.modulate.a - 0.5) < 0.02, "fade entry alpha")
	advance("TITLE", 4.5)
	check(game.ui.overlay_active("TITLE") and demo.modulate.a < 0.6, "timed fade exit")
	advance("TITLE", 2.0)
	check(not game.ui.overlay_active("TITLE"), "gone gate opens after fade")
	var corner := show(authored("ev_gl_demo_02", "TITLE2"))
	var rest: Vector2 = row("TITLE2")["rest"]
	check(corner.font_size == 16 and rest.y == 10 and rest.x + corner.extent.x == 300, "upper-right margin measured from right edge")
	game.session["progress_status"] = "연못으로 가요"
	var progress := show(authored("ev_baseball_exit", "progress_1"))
	rest = row("progress_1")["rest"]
	check(progress.font_size == 12 and progress.font != corner.font and progress.lines[0] == "연못으로 가요", "authored progress uses UI typeface and variable")
	check(rest.y + progress.extent.y == 240 and row("progress_1")["persist"], "authored footer and persistence")
	var profile: Dictionary = game.data.overlay_profiles["profiles"]["ui"]
	profile["force_color"] = false
	profile["outline_enabled"] = false
	var step := {"type": "OVERLAY_UI", "overlay_id": "flag", "anchor": "bottom", "margin_x": 4, "margin_y": 9, "text": "안내\n두 번째", "font": "dialog",
		"color": [9, 11, 13], "font_size": 18, "mode": "scroll", "from": "north", "appear_sec": 0.5, "hold_sec": 0.25,
		"disappear_sec": 0.5, "persist": true}
	var flag := show(step)
	rest = row("flag")["rest"]
	check(flag.font_size == 18 and flag.font != corner.font and flag.lines.size() == 2, "normal UI font and explicit lines")
	check(flag.fill == Color8(9, 11, 13) and flag.edge == 0 and flag.position.y < -flag.extent.y, "edited profile and vertical scroll")
	check(rest.y + flag.extent.y == 231 and absf(rest.x + flag.extent.x * 0.5 - 164) <= 1, "two-line bottom anchor")
	game.ui.map_changed()
	check(game.ui.overlay_active("flag") and not game.ui.overlay_active("TITLE2"), "persist survives map change")
	advance("flag", 1.0)
	check(flag.position.y > rest.y and flag.modulate.a == 1.0, "automatic exit scrolls down")
	advance("flag", 0.5)
	check(not game.ui.overlay_active("flag"), "automatic removal")
	print("OVERLAY_TITLES checks=", checks, " failures=", failures)
	game.queue_free()
	await process_frame
	quit(0 if failures.is_empty() else 1)

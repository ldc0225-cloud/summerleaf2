extends SceneTree
## Unmodified nine-page storybook (and input edge cases using real illustrations).
const Game := preload("res://game.tscn")
const EVENT := "ev_flower1_4_1"
const DT := 1.0 / 60.0
var game
var checks := 0
var failures: Array[String] = []

func _initialize() -> void:
	call_deferred("run")

func check(condition: bool, name: String) -> void:
	checks += 1
	if not condition:
		failures.append(name)

func tick(count := 1) -> void:
	for i in count:
		var fade: Tween = game.ui.fade_tween
		if fade != null and fade.is_valid():
			fade.pause()
			fade.custom_step(DT)
		game.vm.update(DT)

func tap() -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.position = Vector2(200, 100)
	event.pressed = true
	game._unhandled_input(event)

func phase(value: String) -> bool:
	return game.ui.picture_phase == value

func photo(number: int) -> bool:
	var path := "intro01/intro010%d.png" % number
	return game.ui.scene_picture.texture == game.data.texture("images/screen/" + path)

func screen() -> Image:
	await process_frame
	await RenderingServer.frame_post_draw
	return root.get_texture().get_image()

func error(a: Color, b: Color) -> float:
	return Vector3(a.r - b.r, a.g - b.g, a.b - b.b).length()

func run() -> void:
	game = Game.instantiate()
	root.add_child(game)
	game.set_physics_process(false)
	game.startup_phase = 2
	game.vm.abort()
	game.ui.set_fade(0.0, 0.0)
	game.save_data["music_enabled"] = false
	check(game.vm.start(EVENT), "start actual fairy story")
	var screenshot := OS.get_environment("JJANG_STORYBOOK_SCREENSHOT")
	for i in 750:
		if phase("showing"):
			break
		if game.vm.prompt == "talk":
			tap()
		tick()
	check(phase("showing") and photo(0) and game.vm.prompt == "screen", "first authored slide")
	check(game.ui.picture_back.visible and is_zero_approx(game.ui.scene_picture.modulate.a), "black-backed first image starts clear")
	check(game.ui.fade.color.a > 0.98, "entering global fade runs alongside the first page")
	tap()
	tick(59)
	check(phase("showing") and not game.ui.picture_tapped, "tap during transition is ignored")
	tick()
	check(phase("holding") and absf(game.ui.scene_picture.modulate.a - 1.0) < 0.002, "transition ends at original 1 second")
	var first: Image
	if not screenshot.is_empty():
		first = await screen()
	tick(59)
	check(phase("holding") and game.vm.prompt == "screen", "first slide uses separate one-second hold")
	tick()
	check(phase("held") and game.vm.prompt == "talk" and game.ui.dialog.visible, "chapter narration drawn over held page")
	var crossed: Image
	var expected_next := 1
	for i in 4200:
		if game.vm.prompt == "talk":
			tap()
		tick()
		if expected_next <= 8 and phase("crossing") and photo(expected_next):
			check(game.ui.picture_previous.texture == game.data.texture("images/screen/intro01/intro010%d.png" % (expected_next - 1)), "kept prior illustration %d" % expected_next)
			if expected_next == 1:
				tick(30)
				check(absf(game.ui.scene_picture.modulate.a - 0.5) < 0.002 and absf(game.ui.picture_previous.modulate.a - 0.5) < 0.002, "mid-crossfade retains both pages")
				check(game.ui.picture_back.visible and game.ui.picture_back.modulate.a == 1.0, "no world between pages")
				if not screenshot.is_empty():
					crossed = await screen()
					check(crossed.save_png(screenshot) == OK, "captured real transition")
				tick(30)
				if not screenshot.is_empty():
					var last := await screen()
					check(first.get_size() == Vector2i(640, 480), "actual 640x480 framebuffer")
					var matched := 0
					var varied := 0
					for y in range(45, 435, 9):
						for x in range(41, 600, 9):
							var pos := Vector2i(x, y)
							var a := first.get_pixelv(pos)
							var b := last.get_pixelv(pos)
							if error(a, b) > 0.05:
								varied += 1
								if error(a * 0.25 + b * 0.5, crossed.get_pixelv(pos)) < 0.04:
									matched += 1
					check(varied > 100 and matched > varied * 0.95, "render resembles Pygame alpha-over of both real pages, not field bleed")
			expected_next += 1
		if phase("removing"):
			break
	check(expected_next == 9 and phase("removing") and photo(8), "nine pages played before authored removal")
	check(game.ui.fade.color.r == 1.0 and game.ui.fade.color.a < 0.01, "picture starts to leave under newly started white fade")
	tap()
	tick(90)
	check(phase("removing") and game.ui.fade.color.a > 0.99 and absf(game.ui.picture_back.modulate.a - 0.5) < 0.002, "white covers a fading image and matte")
	tick(89)
	check(phase("removing") and game.vm.prompt == "screen", "remove waits original 3 seconds even if tapped")
	tick()
	check(phase("") and not game.ui.scene_picture.visible and game.vm.prompt.is_empty(), "release art and wait for field return")
	tick(91)
	check(game.vm.prompt == "talk" and not game.ui.scene_picture.visible, "next original dialogue on field")
	for i in 500:
		if game.vm.prompt == "talk":
			tap()
		tick()
		if not game.vm.active():
			break
	check(not game.vm.active() and int(game.save_data.get("progress_flower1_1", 0)) == 1005, "story advances original result once")
	# An authored-configuration check without altering the actual story.
	var catalog: Dictionary = game.data.events["LOCAL"]
	catalog["__storybook_smoke"] = {"steps": [
		{"type":"SCREEN", "picture":"intro01/intro0100.png", "auto":false, "bg":"keep", "transition":"wipe", "transition_sec":0.25},
		{"type":"SCREEN", "picture":"intro01/intro0101.png", "force":true, "val":2},
		{"type":"SAY", "text":"다 왔어요."}
	]}
	game.vm.start("__storybook_smoke")
	tick()
	check(phase("showing") and not game.ui.picture_back.visible and game.ui.picture_clip.size.x < 160.0, "optional transparency and wipe")
	tick(30)
	check(phase("holding") and game.ui.picture_clip.size.x == 320.0, "wipe reveals full page")
	tick(119)
	check(phase("holding"), "manual page does not auto-advance")
	tap()
	tap()
	tick()
	check(phase("crossing") and photo(1), "one tap advances exactly one manual page")
	tick(60)
	tap()
	tick(60)
	check(phase("holding") and not game.ui.picture_tapped, "forced page ignores taps")
	tick(60)
	check(phase("held") and game.vm.prompt == "talk", "forced auto page waits two seconds")
	tap()
	tick()
	check(not game.vm.active() and phase(""), "end cleans held screen and texture")
	print("STORYBOOK checks=", checks, " failures=", failures)
	game.ui.set_fade(0.0, 0.0)
	game.music.stop()
	game.music.stream = null
	await process_frame
	game.queue_free()
	await process_frame
	quit(0 if failures.is_empty() else 1)

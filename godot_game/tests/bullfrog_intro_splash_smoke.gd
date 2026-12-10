extends SceneTree
## Replay the original first-meeting branch, including its nested cutscene.
const Game := preload("res://game.tscn")
const Actor := preload("res://runtime/actor.gd")
const DT := 1.0 / 60.0
const EVENT := "ev_flower1_5_5_1"
const NESTED := "ev_flower1_5_5_2"
const PARTY := "player,ally1,ally2,ally3,ally4,ally5,fairy1"
var game
var checks := 0
var failures: Array[String] = []

func _initialize() -> void:
	call_deferred("run")

func need(ok: bool, label: String) -> bool:
	checks += 1
	if not ok:
		failures.append(label)
		push_error(label)
	return ok

func tick() -> void:
	if game.ui.fade_tween != null and game.ui.fade_tween.is_valid():
		game.ui.fade_tween.pause()
		game.ui.fade_tween.custom_step(DT)
	if game.vm.prompt in ["talk", "choice"]:
		game.action()
	game._physics_process(DT)

func splashes() -> Array[Actor]:
	var result: Array[Actor] = []
	for actor: Actor in game.actor_nodes:
		if actor.actor_id == "splash01" and actor.instance_key.begins_with("__effect_"):
			result.append(actor)
	return result

func snapshot() -> Image:
	await process_frame
	await RenderingServer.frame_post_draw
	return root.get_texture().get_image()

func changed_pixels(a: Image, b: Image) -> int:
	var count := 0
	for y in range(0, a.get_height(), 2):
		for x in range(0, a.get_width(), 2):
			if not a.get_pixel(x, y).is_equal_approx(b.get_pixel(x, y)):
				count += 1
	return count

func run() -> void:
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
	game.save_data["mainprogress"] = "010500"
	game.save_data["progress_bullfrog_win"] = 0
	game.set_music_enabled(false)
	game.load_map("bg_pond02", Vector2(744, 412))
	game.ui.set_fade(0.0, 0.0)
	var ids := PARTY.split(",")
	for i in range(1, ids.size()):
		game.place({"target": ids[i], "pos": [700 - (i - 1) % 3 * 16, 403 + (i - 1) / 3 * 16]})
	need(game.vm.start(EVENT), "starts authored meeting choice")
	var fx: Array[Actor] = []
	var saw_falling_frog := false
	var saw_fall := false
	var render := DisplayServer.get_name() != "headless"
	for _i in 1200:
		tick()
		var frog: Array = game.actor_list("bullfrog")
		if not frog.is_empty() and frog[0].position.y < 432 and frog[0].visible:
			saw_falling_frog = true
		if fx.is_empty():
			fx = splashes()
			if not fx.is_empty():
				need(game.vm.top_id == EVENT and game.vm.stack.back()["id"] == NESTED,
					"same nested meeting branch as playing in the field")
				need(saw_falling_frog and not frog.is_empty() and frog[0].position.is_equal_approx(Vector2(912, 432)),
					"bullfrog descends from above before splashing")
				need(game.ui.fade.color.a < 0.1 and is_equal_approx(game.ui.fade.color.r, 160.0 / 255.0),
					"splash starts with the authored blue tint still transparent")
				var points := []
				for actor in fx:
					points.append(actor.position)
					need(actor.frames.size() == 8 and actor.visual.texture != null, "original splash PNG sequence")
				need(points == [Vector2(880, 432), Vector2(880, 400), Vector2(880, 464)],
					"all three authored splash positions")
				if render:
					# Early frames are intentionally small; let the real sequence grow.
					for j in 15:
						tick()
					var with_splash := await snapshot()
					for actor in fx:
						actor.hide()
					var without_splash := await snapshot()
					for actor in fx:
						actor.show()
					need(with_splash.get_size() == Vector2i(640, 480) and changed_pixels(with_splash, without_splash) > 20,
						"water sprite changes visible 640x480 pixels under the tint")
		if game.player.forced_anim == "falldown":
			saw_fall = true
			need(game.ui.fade.color.a < 0.95, "first rotated fall starts before the fade is opaque")
			var party: Array = game.actor_list(PARTY)
			need(party.size() == 7 and party.all(func(actor: Actor) -> bool:
				return actor.forced_anim == "falldown" and actor.forced_hold and actor.frames.size() == 2 and actor.visual.flip_h),
				"all seven use the authored facing and hold the rotated poses")
			break
	need(not fx.is_empty() and saw_fall, "both splashes and falls play")
	game.vm.abort()
	print("BULLFROG_INTRO_SPLASH checks=", checks, " failures=", failures)
	game.queue_free()
	await process_frame
	quit(0 if failures.is_empty() else 1)

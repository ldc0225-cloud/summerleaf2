extends SceneTree
const Game := preload("res://game.tscn")
const FX := preload("res://runtime/field_screen_fx.gd")
var checks := 0
var failures: Array[String] = []

func _initialize() -> void:
	call_deferred("run")

func need(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append(label)
		push_error(label)

func run() -> void:
	var save := OS.get_environment("JJANG_GODOT_TEST_SAVE")
	if not save.get_file().begins_with("jjang-smoke-"):
		quit(3)
		return
	var game = Game.instantiate()
	root.add_child(game)
	game.set_physics_process(false)
	game.startup_phase = 2
	game.vm.abort()
	game.load_map("bg_jjangpu_inside")
	var fx: FX = game.ambient
	need(fx.vignette.visible and not fx.rain_layer.visible, "original first floor darkens only edges")
	game.load_map("bg_jjangpu_inside2")
	need(fx.vignette.visible, "original second floor also loads ambient vignette")
	game.load_map("bg_pond02")
	need(not fx.vignette.visible and fx.rain_layer.visible and fx.drops.size() == 137, "original pond data clears indoor effect and instantiates rain density")
	var drop := fx.drops[0]
	fx.tick(0.2)
	need(fx.drops[0] != drop and fx.rain_velocity.y > fx.rain_velocity.x and fx.rain_velocity.length() > 99.9,
		"authored 10-degree 100px/s rain moves nearly vertically")
	need(game.screen_fx({"kind": "rain", "on": false}) and fx.drops.is_empty(), "authored rain-off clears drops")
	need(game.screen_fx({"kind": "tone", "mode": "cool", "strength": 0.5}) and fx.tone.visible and fx.tone.color.b > fx.tone.color.r, "cool tone uses original preset")
	need(game.screen_fx({"kind": "shake", "amp_px": 8, "freq_hz": 14}), "authored shake command is accepted")
	fx.tick(0.03)
	need(fx.shake.length_squared() > 1.0, "shake advances with physics")
	game.load_map("bg_jjangpu")
	need(fx.settings.is_empty() and fx.shake == Vector2.ZERO and not fx.tone.visible, "map transition resets temporary screen effects")
	var shot := OS.get_environment("JJANG_AMBIENT_SCREENSHOT")
	if not shot.is_empty():
		var sub := SubViewport.new()
		sub.size = Vector2i(320, 240)
		sub.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		root.add_child(sub)
		var flat := ColorRect.new()
		flat.color = Color.WHITE
		flat.size = Vector2(320, 240)
		sub.add_child(flat)
		var effect := FX.new()
		sub.add_child(effect)
		effect.setup()
		effect.configure("vignette", {}, true)
		await process_frame
		await RenderingServer.frame_post_draw
		var frame := sub.get_texture().get_image()
		need(frame.get_pixel(160, 120).r > 0.99 and frame.get_pixel(2, 2).r < 0.60,
			"rendered vignette preserves a bright center and darkens corners")
		sub.queue_free()
		game.load_map("bg_pond02", Vector2(225, 100))
		for _i in 20:
			game._update_camera(1.0 / 60.0)
			await process_frame
		await RenderingServer.frame_post_draw
		need(root.get_texture().get_image().save_png(shot) == OK, "renders original pond plus rain")
	print("FIELD_FX checks=", checks, " failures=", failures)
	game.queue_free()
	await process_frame
	quit(0 if failures.is_empty() else 1)

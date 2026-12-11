extends SceneTree
const Game := preload("res://game.tscn")
const Actor := preload("res://runtime/actor.gd")
const FieldArt := preload("res://runtime/field_art.gd")
const P := preload("res://runtime/bullfrog_battle.gd").Phase
const DT := 1.0 / 60.0
var game
var checks := 0
var failures: Array[String] = []

func _initialize() -> void:
	call_deferred("run")

func need(ok: bool, note: String) -> void:
	checks += 1
	if not ok:
		failures.append(note)
		push_error(note)

func step() -> void:
	for tween in get_processed_tweens():
		tween.pause()
		tween.custom_step(DT)
	if game.vm.prompt in ["talk", "choice"]:
		game.action()
	game._physics_process(DT)

func shot() -> Image:
	await process_frame
	await RenderingServer.frame_post_draw
	return root.get_texture().get_image()

func changed(a: Image, b: Image) -> int:
	var count := 0
	for y in range(0, a.get_height(), 2):
		for x in range(0, a.get_width(), 2):
			if not a.get_pixel(x,y).is_equal_approx(b.get_pixel(x,y)):
				count += 1
	return count

func opaque_cover(parent: Node, z: int, extent: Vector2) -> ColorRect:
	var cover := ColorRect.new()
	cover.color = Color("#4125bb")
	cover.size = extent
	cover.z_index = z
	cover.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(cover)
	return cover

func run() -> void:
	var save := OS.get_environment("JJANG_GODOT_TEST_SAVE")
	if not save.get_file().begins_with("jjang-smoke-"):
		quit(3)
		return
	game = Game.instantiate()
	root.add_child(game)
	game.set_physics_process(false)
	game.set_music_enabled(false)
	game.ui.set_fade(0.0, 0.0)
	const INTRO := "ev_gl_post_demo_mainprogress_sample"
	need(game.vm.active() and game.vm.top_id == INTRO and game.map_id == "bg_jjangpu", "plays real first event")
	var seen := {}
	var title := false
	var shots := OS.get_environment("JJANG_EVENT_LAYER_SHOT_DIR")
	var render := DisplayServer.get_name() != "headless"
	for _i in 6000:
		step()
		title = title or game.ui.overlay_active("TITLE")
		for actor: Actor in game.actor_nodes:
			var id := actor.actor_id
			if id not in ["escape01","escape02","escape03","flower1_"] or seen.has(id) or actor.is_queued_for_deletion() or not actor.visible:
				continue
			if actor.visual.texture == null:
				continue
			seen[id] = true
			if id == "flower1_":
				need(not actor.draw_front and actor.visual.z_as_relative, "the fallen flower keeps ordinary depth")
			else:
				need(actor.draw_front and not actor.visual.z_as_relative and actor.visual.z_index == FieldArt.FOREGROUND_FX_Z, "authored light uses foreground: " + id)
				need(title and is_equal_approx(game.zoom, 1.0 if id == "escape01" else 2.0), "original framing and title order: " + id)
		if seen.has("flower1_"):
			break
	need(seen.size() == 4, "all three sequential effects and final flower appeared")
	# Overlap an actual sprite with an opaque scene plane in the 2x shot.
	# HUD, if present, must win independently of the world's high Z.
	if render:
		var fx: Actor = game._spawn("escape03", "layer-test-escape03", Vector2(752,1920), {"draw_front": true}, true)
		game.camera_pos = Vector2(752,1920)
		game._project_world()
		var scene_cover := opaque_cover(game.view, 100, Vector2(game.view.size))
		var back := await shot()
		fx.hide()
		var no_fx := await shot()
		need(changed(back, no_fx) > 0, "native pixels show authored light over opaque map art")
		fx.show()
		var hud := opaque_cover(game.ui, 75, game.ui.size)
		var ui_over := await shot()
		fx.hide()
		var ui_without := await shot()
		need(changed(ui_over, ui_without) == 0, "opaque HUD still covers foreground effect")
		game._remove_actor(fx)
		hud.queue_free()
		scene_cover.queue_free()
		await process_frame
	game.vm.abort()
	need(game.load_map("bg_pond01", Vector2(160,440)), "loads the original battle field")
	game.ui.set_fade(0.0, 0.0)
	need(game._start_bullfrog({}), "starts the real bullfrog battle")
	var view = game.bullfrog
	var b = view.battle
	var warm := false
	for _i in 1600:
		step()
		if b.phase == P.BOSS_JUMP and b.elapsed >= b.sec("boss_jump1_sec"):
			warm = true
			break
	need(warm and view.boss_sprite.visible and not view.boss_sprite.z_as_relative and view.boss_sprite.z_index == FieldArt.FOREGROUND_FX_Z, "the attacking jump raises only the boss")
	need(view.z_index == -1, "pond surface, leaf geometry, and hazards keep the original layer")
	if warm and render:
		var front := await shot()
		view.boss_sprite.z_as_relative = true
		view.boss_sprite.z_index = 0
		var hidden := await shot()
		need(changed(front, hidden) > 10, "actual flowers no longer obscure the airborne bullfrog")
		view.present_projection()
		if not shots.is_empty():
			front.save_png(shots.path_join("bullfrog-front.png"))
			hidden.save_png(shots.path_join("bullfrog-behind.png"))
	for _i in 500:
		step()
		if b.phase == P.SPLASH:
			break
	need(b.phase == P.SPLASH and not view.boss_sprite.visible and not view.splashes.is_empty(), "boss vanishes into original splash")
	for _i in 500:
		step()
		if b.phase == P.RISE:
			break
	need(b.phase == P.RISE and view.boss_sprite.visible and view.boss_sprite.z_as_relative, "emerging boss goes back to normal depth")
	game._close_bullfrog()
	print("EVENT_LAYERS checks=%d failures=%s" % [checks, failures])
	game.queue_free()
	await process_frame
	quit(0 if failures.is_empty() else 1)

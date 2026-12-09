extends SceneTree

const Game := preload("res://game.tscn")
const Actor := preload("res://runtime/actor.gd")
const DT := 1.0 / 60.0
const PARTY := "player,ally1,ally2,ally3,ally4,ally5,fairy1"
var game
var checks := 0
var failures: Array[String] = []

func _initialize() -> void:
	call_deferred("run")

func need(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append(label)
		push_error(label)

func tick(n: int) -> void:
	for _i in n:
		game._physics_process(DT)

func until(test: Callable) -> bool:
	for _i in 2900:
		if test.call():
			return true
		if not game.vm.active():
			break
		if game.vm.prompt == "talk":
			game.action()
		tick(1)
	return false

func verify_rotated(src: Image, result: Image) -> bool:
	var wh := src.get_size()
	var rot := Vector2i(wh.y, wh.x)
	var offset := Vector2i((wh.x >> 1) - (wh.y >> 1), wh.y - wh.x)
	var at := offset - offset.min(Vector2i.ZERO)
	if result.get_size() != wh.max(offset + rot) - offset.min(Vector2i.ZERO):
		return false
	var pixel_count := 0
	for y in wh.y:
		for x in wh.x:
			var source := src.get_pixel(x, y)
			if source.a < 0.001:
				continue
			pixel_count += 1
			if not source.is_equal_approx(result.get_pixelv(at + Vector2i(wh.y - 1 - y, x))):
				return false
	return pixel_count > 10

func pixels(actor_id: String) -> void:
	var view := SubViewport.new()
	view.size = Vector2i(128, 128)
	view.disable_3d = true
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	var actor := Actor.new()
	actor.setup(actor_id, "render", Vector2(64, 78), {}, game.data, false, game.shade)
	actor.set_feet_shadow_hidden(true)
	view.add_child(actor)
	actor.select_animation("idle")
	await process_frame
	await RenderingServer.frame_post_draw
	var upright := view.get_texture().get_image().get_data()
	actor.select_animation("falldown")
	await process_frame
	await RenderingServer.frame_post_draw
	var first := view.get_texture().get_image().get_data()
	actor.draw_frame(1)
	await process_frame
	await RenderingServer.frame_post_draw
	var second := view.get_texture().get_image().get_data()
	need(upright != first and first != second and upright != second, "640x480 renderer shows both distinct lying poses, not idle")
	need(actor.position == Vector2(64, 78) and is_equal_approx(actor.visual.offset.y + actor.visual.texture.get_height() * 0.5, 20.0), "rendered art uses the 20px source offset without moving the shadow or feet")
	view.queue_free()

func authored(id: String) -> void:
	game.load_map("bg_pond02", Vector2(758, 416))
	game.place({"target": "ally1,ally2,ally3,ally4,ally5,fairy1", "pos": [690, 416], "group": "circle"})
	need(game.vm.start(id), "starts original scene " + id)
	if not until(func() -> bool: return game.player.forced_anim == "falldown"):
		need(false, "original scene reaches fall " + id)
		game.vm.abort()
		return
	var party: Array = game.actor_list(PARTY)
	need(party.size() == 7, "original scene resolves all seven participants")
	for a: Actor in party:
		need(a.frames.size() == 2 and a.frames[0] == a.visual.texture and a.visual.flip_h and a.forced_hold,
			"rotated first pose starts for " + a.actor_id)
	var a: Actor = game.player
	var foot := a.position
	tick(28) # One tick already elapsed in the original event dispatch.
	need(a.visual.texture == a.frames[0], "source first pose lasts 0.5 seconds")
	tick(1)
	need(a.visual.texture == a.frames[1] and a.position == foot, "second pose starts at 0.5s on the same feet")
	tick(150)
	need(a.forced_hold and a.visual.texture == a.frames[1], "the last frame is held past 2s until a later authored pose")
	need(until(func() -> bool: return game.player.forced_anim == "idle"), "original event restores player's idle pose")
	need(a.pose_offset_y == 0.0, "ordinary pictures lose the visual-only offset")
	need(until(func() -> bool: return game.actor_list("ally1")[0].forced_anim == "idle"), "original event separately restores the friends")
	game.vm.abort()
	need(a.forced_frame_ends.is_empty(), "original event cleanup removes the timing override")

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
	game.load_map("bg_pond02", Vector2(758, 416))
	var id: String = game.player.actor_id
	var art: Dictionary = game.data.actor_frames(id, "falldown", false)
	var right: Dictionary = game.data.actor_frames(id, "falldown", true)
	for i in 2:
		var sources: Array = game.data.actor_frames(id, ["seat_idle", "idle"][i], false)["frames"]
		var original: Texture2D = sources[mini(4, sources.size() - 1)]
		need(verify_rotated(original.get_image(), art["frames"][i].get_image()), "source frame four rotates clockwise into the original foot-aligned canvas")
	need(right["frames"][0] == art["frames"][0] and right["flip"] and not art["flip"], "cached source art is shared between handedness variants")
	var run_art: Array = game.data.actor_frames(id, "run", false)["frames"]
	var tickle: Dictionary = game.data.actor_frames(id, "tickle", false)
	need(not run_art.is_empty() and run_art.size() == tickle["frames"].size() and verify_rotated(run_art[0].get_image(), tickle["frames"][0].get_image()), "counter animation uses the original rotated run art")

	authored("ev_flower1_5_5_2")
	authored("ev_flower1_5_5_4B")
	var actor: Actor = game.player
	var wait: float = game.animation_step({"type": "ACTION_ANIM", "anim": "falldown", "mode": "once", "val": 1.0, "frame_sec": "1,3", "dir": "l", "release": "stop"})
	need(is_equal_approx(wait, 1.0) and not actor.right, "one-shot waits and scales supplied durations to one second")
	for _i in 14:
		actor.update_actor(DT, false)
	need(actor.visual.texture == actor.frames[0], "first frame persists up to the scaled quarter-second")
	actor.update_actor(DT, false)
	need(actor.visual.texture == actor.frames[1], "second frame begins exactly a quarter-second in")
	actor.motion(PackedVector2Array([actor.position + Vector2(20, 0)]), 40.0)
	for _i in 46:
		actor.update_actor(DT, false)
	need(actor.forced_anim.is_empty() and actor.path.is_empty(), "release stop clears queued motion")
	need(is_equal_approx(game.animation_step({"type": "ACTION_ANIM", "anim": "falldown", "frame_sec": [0.2, 0.3]}), 0.5), "one-shot defaults to the sum of its durations")
	need(is_zero_approx(game.animation_step({"type": "ACTION_ANIM", "anim": "falldown", "wait": false})), "explicit nonblocking one-shot still applies the animation")
	actor.clear_forced_animation()
	if DisplayServer.get_name() != "headless":
		await pixels(id)
	print("ACTION_POSE checks=", checks, " failures=", failures)
	quit(0 if failures.is_empty() else 1)

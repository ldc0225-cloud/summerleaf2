extends SceneTree

const Game := preload("res://game.tscn")
const Actor := preload("res://runtime/actor.gd")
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

func actor(id: String) -> Actor:
	var matches: Array = game.actor_list(id)
	return null if matches.is_empty() else matches[0]

func advance_until(condition: Callable) -> bool:
	for _i in 2400:
		if condition.call():
			return true
		if not game.vm.active():
			break
		if game.vm.prompt == "talk":
			game.action()
		game._physics_process(1.0 / 60.0)
	return false

func after_group_shadow_step() -> bool:
	if game.vm.stack.is_empty():
		return false
	var state: Dictionary = game.vm.stack.back()
	return state["id"] == "ev_flower1_5_5_4A" and (state["steps"] as Array).slice(0, int(state["cursor"])).any(
		func(entry: Dictionary) -> bool: return entry.get("type") == "TUNE" and str(entry.get("target", "")).contains("tadpole01_5"))

func has_art(a: Actor) -> bool:
	return is_instance_valid(a) and a.visible and a.visual.visible and a.visual.texture != null

func frame(view: SubViewport) -> Image:
	await process_frame
	await RenderingServer.frame_post_draw
	return view.get_texture().get_image()

func pixels() -> void:
	var view := SubViewport.new()
	view.size = Vector2i(320, 240)
	view.disable_3d = true
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	var bg := ColorRect.new()
	var water := Color8(64, 160, 192)
	bg.color = water
	bg.size = Vector2(view.size)
	view.add_child(bg)
	var frog := Actor.new()
	frog.setup("bullfrog", "capture", Vector2(160, 160), {}, game.data, false, game.shade)
	view.add_child(frog)
	var first: Image = await frame(view)
	frog.set_feet_shadow_hidden(true)
	var second: Image = await frame(view)
	frog.set_feet_shadow_hidden(false)
	var third: Image = await frame(view)
	var dark_pixels := 0
	var same_art := 0
	var changed_elsewhere := 0
	var extents := frog.shadow.texture.get_size() * 0.5 + Vector2.ONE
	for y in range(240):
		for x in range(320):
			var before := first.get_pixel(x, y)
			var hidden := second.get_pixel(x, y)
			if not before.is_equal_approx(hidden):
				var delta := (Vector2(x, y) - frog.position).abs()
				if delta.x <= extents.x and delta.y <= extents.y:
					if hidden.is_equal_approx(water) and before.v < hidden.v:
						dark_pixels += 1
				else:
					changed_elsewhere += 1
			elif y < 140 and not hidden.is_equal_approx(water):
				same_art += 1
	need(dark_pixels > 10, "real oval pixels are replaced with water")
	need(same_art > 30 and changed_elsewhere == 0, "real frog art is unchanged outside the oval")
	need(first.get_data() == third.get_data(), "turning the feet shadow back on restores the original pixels")
	view.queue_free()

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
	need(game.vm.start("ev_flower1_5_5_2"), "run actual pre-battle event")
	need(advance_until(func() -> bool: return has_art(actor("bullfrog"))), "frog arrives during the pre-battle story")
	var frog := actor("bullfrog")
	if not has_art(frog):
		quit(1)
		return
	need(frog.position.x == 912.0 and frog.hide_feet_shadow and not frog.shadow.visible, "original entrance TUNE hides only the frog's feet")
	need(game.player.shadow.visible, "other characters keep their shadows")
	game.vm.abort()
	need(game.vm.start("ev_flower1_5_5_4A"), "run actual victory reconciliation")
	need(advance_until(func() -> bool: return has_art(actor("bullfrog")) and actor("bullfrog").position == Vector2(896, 464)), "frog appears at the victory position")
	frog = actor("bullfrog")
	if not has_art(frog):
		quit(1)
		return
	need(not frog.hide_feet_shadow and frog.shadow.visible, "original victory TUNE explicitly shows the frog's feet")
	need(advance_until(after_group_shadow_step), "actual dialogue and fade reach the five tadpoles")
	for id: String in ["bullfrog", "tadpole01_1", "tadpole01_2", "tadpole01_3", "tadpole01_4", "tadpole01_5"]:
		var a := actor(id)
		need(has_art(a) and a.hide_feet_shadow and not a.shadow.visible, "original group TUNE leaves the art visible without an oval: " + id)
	need(has_art(actor("frog01_2")) and actor("frog01_2").shadow.visible, "the parent frogs retain their ovals")
	game.vm.abort()

	game.place({"target": "bullfrog", "pos": [896, 464], "hide_feet_shadow": "yes", "sprite_tilt": 0.0, "persist": true})
	frog = actor("bullfrog")
	var before := frog.position
	frog.set_projection(0.2, 0.4)
	need(is_equal_approx(frog.visual.transform.y.y * 0.4, 0.4), "PLACE sprite tilt affects artwork, not the feet")
	game.tune({"target": "bullfrog", "sprite_tilt": 1.5})
	need(is_equal_approx(frog.visual.transform.y.y * 0.4, 1.0) and frog.position == before and not frog.shadow.visible, "TUNE clamps upright art without changing feet or shadow")
	game.place({"target": "bullfrog"})
	need(not frog.shadow.visible, "PLACE with no flag does not reset an existing toggle")
	game.change_event_actor({"target": "bullfrog", "to": "frog01"})
	need(frog.actor_id == "frog01" and not frog.shadow.visible, "retargeting does not revive a hidden oval")
	game.load_map("bg_pond02", before)
	frog = actor("bullfrog")
	need(has_art(frog) and not frog.shadow.visible and frog.sprite_upright == 0.0, "persisted PLACE restores the art options including zero tilt")
	game.tune({"target": "bullfrog", "hide_feet_shadow": false})
	need(frog.shadow.visible, "explicit false restores a placed actor's oval")

	game.load_map("bg_pond01", Vector2(550, 480))
	need(game._start_bullfrog({}), "enter real battle on the original arena")
	need(not game.player.shadow.visible, "activity independently suppresses the field player's oval")
	game.tune({"target": "player", "hide_feet_shadow": true})
	game.tune({"target": "player", "hide_feet_shadow": false})
	need(not game.player.shadow.visible, "a TUNE cannot undo the active battle's independent suppression")
	game.tune({"target": "player", "hide_feet_shadow": true})
	game._close_bullfrog()
	need(not game.player.shadow.visible and game.player.visible, "battle exit respects an authored hide and restores the body")
	game.tune({"target": "player", "hide_feet_shadow": false})
	need(game.player.shadow.visible, "the field oval can be restored normally on exit")
	if DisplayServer.get_name() != "headless":
		await pixels()
	print("POND_SHADOW checks=", checks, " failures=", failures)
	quit(0 if failures.is_empty() else 1)

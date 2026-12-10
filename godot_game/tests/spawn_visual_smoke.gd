extends SceneTree

const Game := preload("res://game.tscn")
const Actor := preload("res://runtime/actor.gd")
const POND := "bg_pond02"
const FROGS := {"frog01_1": Vector2(64, 416), "frog01_2": Vector2(528, 80), "frog01_3": Vector2(624, 416)}
const WATER := Color8(64, 160, 192)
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

func sample(a: Actor, view: SubViewport) -> Rect2i:
	await process_frame
	await RenderingServer.frame_post_draw
	var im := view.get_texture().get_image()
	var bounds := Rect2i()
	for y in range(int(a.position.y)):
		for x in range(im.get_width()):
			if not im.get_pixel(x, y).is_equal_approx(WATER):
				bounds = bounds.expand(Vector2i(x, y)) if bounds.has_area() else Rect2i(x, y, 1, 1)
	return bounds

func pixels(real: Actor) -> void:
	var view := SubViewport.new()
	view.size = Vector2i(128, 128)
	view.disable_3d = true
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	var bg := ColorRect.new()
	bg.color = WATER
	bg.size = Vector2(view.size)
	view.add_child(bg)
	var frog := Actor.new()
	frog.setup(real.actor_id, real.instance_key, Vector2(64, 96), real.authored, game.data, false, game.shade)
	frog.set_feet_shadow_hidden(true)
	view.add_child(frog)
	var enlarged: Rect2i = await sample(frog, view)
	frog.set_base_zoom(1.0)
	var small: Rect2i = await sample(frog, view)
	need(small.size.x > 0 and absf(enlarged.size.x - 1.5 * small.size.x) <= 2.0, "actual pond art is 1.5x wide")
	need(small.size.y > 0 and absf(enlarged.size.y - 1.5 * small.size.y) <= 2.0 and absi(enlarged.end.y - small.end.y) <= 1, "actual pond art grows upward at fixed feet")
	frog.set_entity_fx({"zoom": 0.75}, false)
	var reduced: Rect2i = await sample(frog, view)
	need(absf(reduced.size.x - 0.75 * small.size.x) <= 2.0 and absi(reduced.end.y - small.end.y) <= 1,
		"ENTITY_FX resizes rendered pixels around the same feet")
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
	need(game.load_map(POND, Vector2(758, 416)), "load original pond")
	for key: String in FROGS:
		var a: Actor = game.actors_by_key.get(key)
		need(is_instance_valid(a) and is_equal_approx(a.base_zoom, 1.5), "original 1.5x spawn art: " + key)
		need(a.position == FROGS[key] and a.scale == Vector2.ONE and a.shadow.scale == Vector2.ONE, "spawn and feet/oval unchanged: " + key)
		need(a.visual.texture != null and a.visual.material == null, "mode off and zoom-only draw without tint: " + key)
		need(game._npc_blocker(a.position + Vector2(9, -4), a.z_index) == a and game._npc_blocker(a.position + Vector2(10, -4), a.z_index) == null, "same original collision box: " + key)
		need(a.right == (key == "frog01_1") and a.animation_state.ends_with("_r" if a.right else "_l"), "initial facing selects matching artwork: " + key)

	var frog: Actor = game.actors_by_key["frog01_1"]
	if DisplayServer.get_name() != "headless":
		await pixels(frog)
	game.tune({"target": "frog01_1", "hide_feet_shadow": true})
	frog.set_dir("left")
	frog.select_animation("idle")
	game.entity_fx({"target": "frog01_1", "mode": "tint", "color": "4,200,11"})
	need(frog.visual.material != null and is_equal_approx(frog.base_zoom, 1.5), "temporary event tint composes with the source size")
	game._event_ended("test", true)
	need(frog.visual.material == null and is_equal_approx(frog.base_zoom, 1.5), "event cleanup restores untinted 1.5x baseline")
	need(not frog.right and not frog.shadow.visible, "visual baseline does not undo live facing and shadow changes")
	game.load_map("bg_pond01", Vector2(550, 480))
	game.load_map(POND, Vector2(758, 416))
	frog = game.actors_by_key["frog01_1"]
	need(frog.right and frog.shadow.visible and is_equal_approx(frog.base_zoom, 1.5), "re-enter original pond with fresh spawn")
	game.place({"target": "frog01_1", "dir": "left", "zoom": 1.25, "persist": true})
	game.load_map("bg_pond01", Vector2(550, 480))
	game.load_map(POND, Vector2(758, 416))
	frog = game.actors_by_key["frog01_1"]
	frog.select_animation("idle")
	need(not frog.right and is_equal_approx(frog.base_zoom, 1.25), "saved placement retains explicit size and direction")
	game.entity_fx({"target": "frog01_1", "mode": "pulse", "color": "255,250,100", "persist": true})
	game._event_ended("test", true)
	need(frog.visual.material != null and frog.fx_pulse, "event persistence remains separate from the definition")
	game.load_map(POND, Vector2(758, 416))
	frog = game.actors_by_key["frog01_1"]
	need(frog.visual.material != null and is_equal_approx(frog.base_zoom, 1.25), "saved event effect roundtrips separately")


	# The editor's ENTITY_FX zoom is an absolute art size; targeted ZOOM
	# multiplies it and leaves world camera and collision alone.
	var camera_before: float = game.zoom
	var feet := frog.position
	game.entity_fx({"target": "frog01_1", "zoom": 1.75})
	need(is_equal_approx(frog.art_zoom(), 1.75) and is_equal_approx(frog.base_zoom, 1.25)
		and frog.position == feet and frog.shadow.scale == Vector2.ONE and frog.visual.material != null
		and game._npc_blocker(feet + Vector2(9, -4), frog.z_index) == frog
		and game._npc_blocker(feet + Vector2(10, -4), frog.z_index) == null,
		"isolated zoom changes art without replacing existing tint, foot, oval or placement size")
	game.place({"target": "frog01_1", "persist": true})
	need(float(game.save_data["placed_by_map"][POND]["frog01_1"]["zoom"]) == 1.25,
		"unrelated save during temporary zoom records authored placement only")
	need(game.set_zoom({"target": "frog01_1", "strength": 0.5, "instant": true}) == 0.0
		and is_equal_approx(frog.art_zoom(), 0.875) and game.zoom == camera_before
		and is_equal_approx(frog.visual.transform.x.length(), 0.875),
		"targeted instant multiplies only the frog art")
	var duration: float = game.set_zoom({"target": "frog01_1", "val": 0.75, "duration": 0.2})
	for frame in 13:
		frog.update_actor(1.0 / 60.0, false)
	need(is_equal_approx(duration, 0.2) and is_equal_approx(frog.art_zoom(), 1.3125)
		and game.zoom == camera_before, "duration alias finishes at target without affecting camera")
	game._event_ended("test", true)
	need(is_equal_approx(frog.art_zoom(), 1.25) and frog.visual.material != null, "event clears both temporary zoom controls")
	game.entity_fx({"target": "frog01_1", "mode": "off", "zoom": 0.75, "persist": true})
	game.load_map(POND, Vector2(758, 416))
	frog = game.actors_by_key["frog01_1"]
	need(is_equal_approx(frog.art_zoom(), 0.75) and frog.visual.material == null
		and is_equal_approx(frog.base_zoom, 1.25), "persisted zoom-only attracts no tint and survives map reload")
	game.entity_fx({"target": "frog01_1", "action": "stop"})
	need(is_equal_approx(frog.art_zoom(), 1.0), "temporary stop clears zoom")
	game._event_ended("test", true)
	need(is_equal_approx(frog.art_zoom(), 0.75), "cleanup restores persisted zoom after stop")
	game.entity_fx({"target": "frog01_1", "action": "stop", "persist": true})
	game.load_map(POND, Vector2(758, 416))
	frog = game.actors_by_key["frog01_1"]
	need(is_equal_approx(frog.art_zoom(), 1.0) and frog.visual.material == null,
		"persistent stop survives re-entry without mutating the placement size")

	var spec: Dictionary = game.data.characters["flower_fairy1"].duplicate(true)
	spec["dir"] = "right"
	spec["entity_fx"] = {"mode": "tint", "color": "30,60,90", "zoom": 1.25}
	var fairy := Actor.new()
	fairy.setup("flower_fairy1", "definition", Vector2.ZERO, spec, game.data, false, game.shade)
	game.props.add_child(fairy)
	need(not fairy.right, "original type-level left-facing spawn overrides top-level direction")
	need(fairy.visual.material != null and not fairy.fx_pulse and is_equal_approx(fairy.base_zoom, 1.25), "type fallback keeps tint and size")
	fairy.set_entity_fx({"mode": "off"}, false)
	need(fairy.visual.material == null, "temporary effect clears baseline tint")
	fairy.restore_entity_tint()
	need(fairy.visual.material != null, "non-persistent replacement restores definition tint")
	var clear := Actor.new()
	spec["spawn_state"] = {"entity_fx": {"action": "off", "zoom": 1.5}}
	spec["zoom"] = 1.1
	clear.setup("flower_fairy1", "clear", Vector2.ZERO, spec, game.data, false, game.shade)
	game.props.add_child(clear)
	need(clear.visual.material == null and is_equal_approx(clear.base_zoom, 1.0), "action off takes precedence over tint and zoom")
	print("SPAWN_VISUAL checks=", checks, " failures=", failures)
	quit(0 if failures.is_empty() else 1)

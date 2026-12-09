extends SceneTree

const Game := preload("res://game.tscn")
var game
var count := 0
var failures: Array[String] = []

func _initialize() -> void:
	call_deferred("run")

func need(ok: bool, message: String) -> void:
	count += 1
	if not ok:
		failures.append(message)
		push_error(message)

func camera_zoom(amount: float, duration := 0.0) -> void:
	game.set_zoom({"val": amount, "duration_sec": duration})
	game._update_camera(0.0)

func ticks(amount: int) -> void:
	for _i in amount:
		game._physics_process(1.0 / 60.0)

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
	game.preview_mode = true
	game.session["gamestart"] = 2
	game.session["field_boot_ready"] = 1
	game.save_data["mainprogress"] = "010200"
	game.save_data["progress_flower1_1"] = 1009
	var point := Vector2(656, 2146)
	need(game.load_map("bg_jjangpu", point), "load unmodified map")
	need(game.zoom_detail_props.is_empty(), "no existing asset is auto-opted-in")
	camera_zoom(1.0)
	need(game.actor_list("flower1")[0].visual.visible, "existing plants stay visible without opt-in")
	# Type definitions only change in memory for the test, as if saved through
	# the object Def modal. Real map rows and imported textures aren't changed.
	game.data.objects["flower1"]["hide_when_zoomed_out"] = true
	game.data.objects["tree1"]["hide_when_zoomed_out"] = true
	game.data.objects["wateringcan2"]["hide_when_zoomed_out"] = true
	need(game.load_map("bg_jjangpu", point), "type definition loads on real map")
	var flower = game.actor_list("flower1")[0]
	var other_id := str(flower.instance_key)
	var tree = game.actor_list("tree1")[0]
	need(game.zoom_detail_props.size() == 34 and not flower.visual.visible and flower.visible,
		"type is inherited by all 34 authored flower instances, including when loading already zoomed out")
	need(tree.visual.visible, "collision tree stays visible even when mistakenly opted in")
	need(not game.data.objects["wateringcan2"].is_empty(), "original carryable definition is present")
	var marked = game._spawn("wateringcan2", "test_can", point, game.data.objects["wateringcan2"].duplicate(true), true)
	need(marked.visual.visible and not game.zoom_detail_props.has(marked), "holdable prop ignores detail hiding")
	var interact: Dictionary = game.data.objects["flower1"].duplicate(true)
	interact["interact"] = {"enabled": true, "bindings": [{"event_id": "ev_char_nachos_a"}]}
	var active = game._spawn("flower1", "test_active", point, interact, true)
	need(active.visual.visible and not game.zoom_detail_props.has(active), "interactable prop ignores detail hiding")
	var placeholder: Dictionary = game.data.objects["flower1"].duplicate(true)
	placeholder["hide_when_zoomed_out"] = false
	var unmarked = game._spawn("flower1", "test_unmarked", point, placeholder, true)
	need(unmarked.visual.visible, "explicit per-instance false also remains visible")
	game._remove_actor(marked)
	game._remove_actor(active)
	game._remove_actor(unmarked)

	camera_zoom(2.0)
	var base_alpha: float = flower.visual.self_modulate.a
	need(flower.visual.visible and base_alpha > 0.99, "2× field shows decor fully")
	game.set_perspective({"val": 0.12, "duration_sec": 0.0}, "TILT")
	game._update_camera(0.0)
	need(flower.visual.visible and is_equal_approx(flower.visual.self_modulate.a, base_alpha), "tilt alone cannot hide decor")
	camera_zoom(1.0, 1.0)
	ticks(18)
	var mid_alpha: float = flower.visual.self_modulate.a
	need(flower.visual.visible and mid_alpha > 0.25 and mid_alpha < 0.75, "real camera tween gradually fades around 1.7×")
	ticks(12)
	need(is_equal_approx(game.zoom, 1.5) and not flower.visual.visible and flower.visible,
		"halfway through 2×→1× zoom the sprite is hidden, but entity is still present")
	var anim_before: float = flower.anim_elapsed
	ticks(20)
	need(is_equal_approx(anim_before, flower.anim_elapsed), "hidden animation work stops")
	var initial: Vector2 = flower.position
	flower.motion(PackedVector2Array([initial + Vector2(8, 0)]), 60.0)
	ticks(9)
	need(flower.position.x > initial.x + 7.9 and flower.path.is_empty(), "explicit event movement still advances while hidden")
	game.carry({"target": other_id, "action": "pick"})
	need(game.carried == null and not flower.visual.visible, "a decoration cannot be picked up by CARRY")
	var raised = game._spawn("wateringcan2", "zoom_test_can", point, game.data.objects["wateringcan2"].duplicate(true), true)
	game.carry({"target": "zoom_test_can", "action": "pick"})
	need(game.carried == raised and raised.visual.visible, "a real holdable prop stays visible while flying to the hand")
	game.carry({"action": "drop", "pos": [point.x, point.y]})
	ticks(30)
	need(game.carried == null and raised.visual.visible and raised.position == point, "a real holdable stays visible after landing while zoomed out")
	game._remove_actor(raised)
	camera_zoom(1.0)
	camera_zoom(2.0, 1.0)
	ticks(42)
	need(flower.visual.visible and absf(flower.visual.self_modulate.a - mid_alpha) < 0.015 and flower.anim_elapsed > anim_before,
		"zooming back restores appearance and resumes animation")
	game.tune({"target": other_id, "visible": false})
	ticks(18)
	need(not flower.visible and not flower.visual.is_visible_in_tree(), "zoom cannot undo an event that hid an entity")
	game.tune({"target": other_id, "visible": true})
	camera_zoom(1.0)
	game.change_event_actor({"target": other_id, "to": "bush1"})
	need(flower.visual.visible and not game.zoom_detail_props.has(flower), "changing to an unmarked definition restores visibility at wide zoom")
	game.change_event_actor({"target": other_id, "to": "flower1"})
	need(not flower.visual.visible and game.zoom_detail_props.has(flower), "changing to opted-in art reapplies the wide setting")
	game._remove_actor(flower)
	camera_zoom(2.0)
	need(not game.zoom_detail_props.has(flower), "removed props are unregistered before the next fade")
	print("ZOOM_DETAIL checks=", count, " failures=", failures)
	game.queue_free()
	await process_frame
	quit(0 if failures.is_empty() else 1)

extends SceneTree

const Game := preload("res://game.tscn")
const Actor := preload("res://runtime/actor.gd")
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

func step() -> void:
	game._physics_process(1.0 / 60.0)

func click_world(at: Vector2) -> void:
	# Each fixture is a fresh single click rather than a double-click.
	game._clear_ground_feedback()
	game._update_camera(1.0 / 60.0)
	var e := InputEventMouseButton.new()
	e.position = game._world_to_hud(at)
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = true
	game._unhandled_input(e)

func route(target: Vector2, npc: Actor) -> float:
	var entered := false
	var detour := 0.0
	for i in 320:
		step()
		var d: Vector2 = game.player.position - npc.position
		if game._npc_blocker(game.player.position, 0) == npc:
			entered = true
		if absf(d.x) < 10.0:
			detour = d.y
		if game.walk_target == null:
			break
	need(not entered, "touch route does not cross the same-layer feet")
	need(game.player.position.distance_to(target) < 1.0, "touch route reaches the original destination")
	return detour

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
	game.save_data["mainprogress"] = "000000"
	game.save_data["progress_flower1_1"] = 0
	need(game.load_map("bg_pond02", Vector2(579, 412)), "loads the original Pond 2 mask")
	var frog: Actor = game.actor_list("frog01_3")[0]
	var base := Vector2(624, 416)
	need(frog.position == base and frog.z_index == 0 and game._walkable(base), "original frog stands on color-zero walkable ground")
	for offset: Vector2 in [Vector2.ZERO, Vector2(9, 0), Vector2(-9, 0), Vector2(0, -7)]:
		need(not game._field_walkable(base + offset), "original feet interior blocks at " + str(offset))
	for offset: Vector2 in [Vector2(10, 0), Vector2(-10, 0), Vector2(0, -8), Vector2(0, 1)]:
		need(game._field_walkable(base + offset), "original open boundary at " + str(offset))
	frog.hide()
	need(not game._field_walkable(base), "render-only visibility does not change NPC list membership")
	frog.show()
	need(game._field_walkable(base, frog), "NPC can test its own position without self-collision")
	frog.z_index = 2
	need(game._field_walkable(base), "compare with the destination terrain layer rather than player Z")
	frog.z_index = 0
	var goal := base + Vector2(45, -4)
	click_world(goal)
	need(game.walk_target != null and not game.vm.active(), "one touch issues an ordinary walk request")
	var detour := route(goal, frog)
	need(detour <= -8.0 or detour >= 1.0, "route goes visibly around the obstruction")

	# The stored segment was valid when it was planned. An NPC can move onto
	# it on a later frame; the live walk check must stop and replan.
	game.player.position = base + Vector2(-45, -4)
	frog.position = base + Vector2(0, 18)
	click_world(goal)
	need(game.walk_target != null, "start a clear straight touch route")
	for i in 10:
		step()
	frog.position = base
	route(goal, frog)
	# An NPC placed on top of the player does not move them while idle.
	game.player.position = base
	step()
	need(game.player.position == base, "no idle push or teleport in an overlap")
	click_world(goal)
	var walk_start: Vector2 = game.player.position
	step()
	var recovery: Vector2 = game.player.position - walk_start
	need(recovery.length() > 0.1 and recovery.length() <= 2.0, "walking while overlapped takes one grounded escape step")
	for i in 320:
		step()
		if game.walk_target == null:
			break
	need(game.player.position.distance_to(goal) < 1.0, "the same tap still reaches the destination after leaving the overlap")

	# Existing actor removal and type changes must keep the compact NPC list clean.
	game.place({"target": "frog01_3", "action": "remove"})
	need(game._field_walkable(base), "removing the NPC also removes its collision")
	game.place({"target": "bullfrog", "pos": [624, 416]})
	var boss: Actor = game.actor_list("bullfrog")[0]
	need(game._npc_blocker(base, 0) == boss, "a character created by PLACE is a live blocker")
	game.change_event_actor({"target": "bullfrog", "to": "signpost01"})
	need(not game.field_npcs.has(boss), "changing a character to a prop removes its NPC collision")
	if boss.is_prop:
		game._replace_actor_skin(boss, "bullfrog")
	need(game.field_npcs.has(boss) and game._npc_blocker(base, 0) == boss, "changing back restores NPC membership exactly once")

	need(game.load_map("bg_jjangpu", Vector2(808, 2284)), "loads original Jjangpu")
	var broccoli: Actor = game.actor_list("broccoli_a")[0]
	need(broccoli.position == Vector2(832, 2288) and not game._field_walkable(broccoli.position), "Broccoli uses the same restored rule in town")
	var nachos: Actor = game.actor_list("nachos_a")[0]
	nachos.position = broccoli.position + Vector2(-10.5, -4)
	nachos.origin = nachos.position
	nachos.roam_clock = 30.0
	nachos.motion(PackedVector2Array([broccoli.position + Vector2(15, -4)]), 75.0)
	nachos.ambient_path = true
	var before := nachos.position
	step()
	need(nachos.position == before and nachos.path.is_empty(), "active roaming cannot walk into another NPC")
	nachos.motion(PackedVector2Array([broccoli.position + Vector2(15, -4)]), 75.0)
	step()
	need(nachos.position.x > before.x and not nachos.path.is_empty(), "authored path is not mistaken for a roaming path")
	print("NPC_COLLISION checks=", checks, " failures=", failures)
	quit(0 if failures.is_empty() else 1)

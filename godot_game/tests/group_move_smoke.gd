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

func npc(id: String) -> Actor:
	var actors: Array = game.actor_list(id)
	return null if actors.is_empty() else actors[0]

func advance_to(condition: Callable, limit: int = 2400) -> bool:
	for i in limit:
		step()
		if condition.call():
			return true
		if not game.vm.active():
			break
		if game.vm.prompt == "talk":
			game.action()
	return false

func pose_event(map: String, at: Vector2, id: String) -> void:
	game.vm.abort()
	need(game.load_map(map, at) and game.vm.start(id), "start original " + id)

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
	pose_event("bg_pond02", Vector2(760, 416), "ev_flower1_5_5_2")
	var frog := npc("frog01_3")
	if frog == null:
		quit(1)
		return
	frog.set_dir("left")
	frog.motion(PackedVector2Array([frog.position + Vector2(-100, 0)]), 10.0)
	need(advance_to(func() -> bool: return game.vm.prompt == "talk" and not frog.path.size()), "the actual first pond dialogue starts after frog01_3 turns and stops its old path")
	need(frog.right and frog.animation_state.ends_with("_r"), "dir:player rotates the actual frog image toward the player")

	pose_event("bg_pond02", Vector2(768, 416), "ev_flower1_5_5_4A")
	need(advance_to(func() -> bool: return game.vm.prompt == "talk" and "아줌마~" in game.ui.copy.text), "the actual gathering waits for all five tadpoles")
	# Independent original Python formation values for center (896,336), r=30,
	# starting at north and moving clockwise in JSON target order.
	var expected := [
		Vector2(896.000000, 306.000000), Vector2(924.531695, 326.729490),
		Vector2(913.633558, 360.270510), Vector2(878.366442, 360.270510),
		Vector2(867.468305, 326.729490)]
	for i in expected.size():
		var tadpole := npc("tadpole01_%d" % (i + 1))
		need(tadpole != null and tadpole.path.is_empty() and tadpole.position.distance_to(expected[i]) < 0.08,
			"authored tadpole %d reaches its own point before speaking" % (i + 1))
		need(tadpole != null and tadpole.visual.visible and not tadpole.shadow.visible, "the tadpole remains drawn without its oval %d" % i)

	pose_event("bg_jjangpu_inside", Vector2(376, 368), "ev_flower1_5_2")
	need(advance_to(func() -> bool:
		var rows: Array = game.actor_list("all_npcs")
		return not rows.is_empty() and not rows[0].path.is_empty() and game.vm.prompt.is_empty()),
		"the actual indoor scene begins moving all NPCs")
	var indoors: Array = game.actor_list("all_npcs")
	need(indoors.size() == 5 and not indoors.has(game.player), "the group uses real roster size, not lexical target count or player")
	for i in indoors.size():
		var actor: Actor = indoors[i]
		var destination := Vector2(311, 430) + Vector2.from_angle(-PI * 0.5 + TAU * i / indoors.size()) * 50.0
		need(not actor.path.is_empty() and actor.path[-1].distance_to(destination) < 0.08, "indoor all_npcs gets original slot %d" % i)
	game.vm.abort()

	game.load_map("bg_pond02", Vector2(720, 414))
	var group := {"target": ["frog01_2", "missing", ["frog01_3", "frog01_2"]],
		"pos": [[600, 414], [620, 415]], "group_layout": "bottom", "spacing": "12.5"}
	game.vm._move_actors(group, false)
	var one := npc("frog01_2")
	var two := npc("frog01_3")
	need(one.path == PackedVector2Array([Vector2(600, 414), Vector2(620, 415)]) and
		two.path == PackedVector2Array([Vector2(600, 426.5), Vector2(620, 427.5)]), "array aliases, duplicate and absent targets produce correct offsets on every waypoint")
	var old_position := two.position
	game.vm._move_actors({"target": "frog01_3", "dir": "invalid"}, false)
	need(not two.path.is_empty(), "an unknown direction-only token does not cancel the current motion")
	game.vm._move_actors({"target": "frog01_3", "face": "toward_player"}, false)
	need(two.right and two.path.is_empty() and two.position == old_position, "valid face alias cancels the queued walk without teleporting")

	game.vm._move_actors({"target": ["frog01_2", "frog01_3"], "pos": [710, 415],
		"formation": "r", "spacing": 20, "instant": true, "dir": "player"}, false)
	need(one.position == Vector2(710, 415) and two.position == Vector2(730, 415) and one.right and not two.right,
		"group instant sets each destination then correctly faces the player")
	need(one.origin == one.position and two.origin == two.position, "instant also updates each actor's authored roaming origin")
	print("GROUP_MOVE checks=", checks, " failures=", failures)
	quit(0 if failures.is_empty() else 1)

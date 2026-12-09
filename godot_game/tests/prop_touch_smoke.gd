extends SceneTree

const Game := preload("res://game.tscn")
const Route := preload("res://runtime/field_route.gd")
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

func tick() -> void:
	game._physics_process(1.0 / 60.0)

func click(at: Vector2) -> void:
	var event := InputEventMouseButton.new()
	event.position = at
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = true
	game._unhandled_input(event)

func body(actor: Variant) -> Vector2:
	return (actor.visual.get_global_transform() * actor.visual.get_rect().get_center()) * Vector2(game.HUD_SIZE) / Vector2(game.view.size)

func pose(at: Vector2) -> void:
	game.player.position = at
	game.player.previous = at
	game.camera_target = "player"
	game.camera_damping = 0.0
	game._update_camera(1.0 / 60.0)
	game._sync_field_hints()

func no_prompt(actor: Variant) -> bool:
	for hint: Dictionary in game.ui.field_hints:
		if hint.get("actor") == actor:
			return false
	return true

func stand_back(actor: Variant, distance := 75.0) -> Vector2:
	var foot: Vector2 = actor.position
	for axis in [Vector2.DOWN, Vector2.LEFT, Vector2.RIGHT, Vector2.UP,
			Vector2(1, -1).normalized(), Vector2(1, 1).normalized()]:
		var at: Vector2 = foot + axis * distance
		if not game._walkable(at) or not Route.is_clear(at, foot + axis * 30.0, game._walkable):
			continue
		pose(at)
		if Rect2(10, 32, 300, 200).has_point(body(actor)):
			return at
	need(false, "original prop has a walkable approach with the body on screen")
	return game.player.position

func walk_to_prop() -> void:
	for _frame in 200:
		tick()
		if game.vm.active():
			tick()
			return
		if game.approach_actor == null:
			return

func flower(progress: int) -> Variant:
	game.load_map("bg_jjangpu", Vector2(800, 1986))
	game.session.erase("progress_flower1_1")
	game.session.erase("progress_flower1_ground")
	game.save_data["progress_flower1_1"] = progress
	game.save_data["progress_flower1_ground"] = 0
	if game.actor_list("flower1_").is_empty():
		game.place({"target": "flower1_", "pos": [800, 1986]})
	return game.actor_list("flower1_")[0]

func run() -> void:
	var save := OS.get_environment("JJANG_GODOT_TEST_SAVE")
	if not save.get_file().begins_with("jjang-smoke-") or FileAccess.file_exists(save):
		quit(3)
		return
	game = Game.instantiate()
	root.add_child(game)
	game.set_physics_process(false)
	game.startup_phase = 2
	game.vm.abort()
	game.session["gamestart"] = 2
	game.session["field_boot_ready"] = 1
	game.save_data["mainprogress"] = "010200"
	need(game.load_map("bg_jjangpu", Vector2(880, 2304)), "loads original signpost map")
	var sign: Variant = game.actor_list("signpost01")[0]
	# This case isolates the prop path: normally a roaming NPC that overlaps
	# the sign is the higher-priority target, just as in the source game.
	for actor in game.actor_nodes:
		if actor != game.player and not actor.is_prop:
			actor.hide()
	var start := stand_back(sign)
	need(no_prompt(sign) and game.blockers.has(sign), "solid signpost is outside its original prompt range")
	click(body(sign))
	need(game.approach_actor == sign and game.player.position == start and not game.vm.active(),
		"one body tap queues the actual signpost and does not teleport")
	walk_to_prop()
	need(game.data.event("ev_baseball_demo").is_empty() and not game.vm.active(),
		"the legacy signpost's missing event is not substituted at runtime")
	need(game.player.position.distance_to(start) > 30 and game.approach_actor == null,
		"the signpost is reached by ordinary movement despite the stale binding")
	# Repair only this in-memory test instance; do not guess the designer's event.
	sign.authored["interact"]["bindings"] = [{"event_id": "ev_baseball_enter"}]
	stand_back(sign)
	click(body(sign))
	walk_to_prop()
	need(game.vm.top_id == "ev_baseball_enter" and game.vm.prompt == "choice",
		"the solid signpost triggers a valid real event when linked in the fixture")
	game.vm.abort()

	var plant: Variant = flower(1001)
	stand_back(plant, 31.0)
	need(no_prompt(plant), "16-pixel flower prompt remains hidden farther away")
	click(body(plant))
	need(game.vm.top_id == "ev_flower1_1" and game.vm.active(),
		"a direct prop press inside the original 40px minimum triggers without walking")
	game.vm.abort()

	plant = flower(1001)
	start = stand_back(plant)
	click(body(plant))
	need(game.approach_actor == plant and not game.vm.active(), "one distant flower touch queues its authored binding")
	walk_to_prop()
	need(game.vm.top_id == "ev_flower1_1" and game.vm.prompt == "talk" and "빛나는 꽃" in game.ui.copy.text,
		"arriving triggers the real story dialogue")
	need(game.carried == null and game.player.position.distance_to(start) > 25, "does not bypass story to pick up a holdable")
	for _frame in 400:
		if not game.vm.active():
			break
		if game.vm.prompt == "talk":
			game.action()
		tick()
	need(game.lookup("progress_flower1_1") == 1002 and game.carried == plant,
		"the authored CARRY and progress happen at the end of the original event")

	plant = flower(1001)
	stand_back(plant)
	click(body(plant))
	game.session["progress_flower1_1"] = 2000
	walk_to_prop()
	need(not game.vm.active() and game.carried == null and game.approach_actor == null,
		"changed progress is rechecked at arrival and cannot pick up the blocked item")

	plant = flower(1001)
	start = stand_back(plant)
	click(body(plant))
	plant.visible = false
	tick()
	need(game.approach_actor == null and game.walk_target == null and not game.vm.active(),
		"hidden prop cancels approach")
	plant.visible = true
	pose(start)
	var real_mask: Image = game.walk_mask
	game.walk_mask = Image.create(real_mask.get_width(), real_mask.get_height(), false, Image.FORMAT_RGB8)
	game.walk_mask.fill(Color.BLACK)
	click(body(plant))
	need(game.approach_actor == null and not game.vm.active(), "a blocked original destination cannot trigger from far away")
	game.walk_mask = real_mask

	pose(start)
	click(body(plant))
	tick()
	click(game._world_to_hud(start))
	for _frame in 100:
		tick()
	need(game.approach_actor == null and not game.vm.active(), "changing one's mind with a ground tap cancels the pending prop")

	need(game.load_map("bg_jjangpu", Vector2(880, 2304)), "returns to baseball/event-zone fixture")
	pose(Vector2(880, 2304))
	click(game._world_to_hud(Vector2(866, 2318)))
	tick()
	need(game.vm.top_id == "ev_baseball_enter" and game.vm.prompt == "choice",
		"existing entry zone still takes precedence near the sign")
	game.vm.abort()

	print("PROP_TOUCH checks=", checks, " failures=", failures)
	quit(0 if failures.is_empty() else 1)

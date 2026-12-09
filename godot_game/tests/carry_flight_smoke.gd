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

func step(dt := 1.0 / 60.0) -> void:
	game._physics_process(dt)

func advance_to(condition: Callable, count := 900) -> bool:
	for i in count:
		step()
		if condition.call():
			return true
		if game.vm.prompt == "talk":
			game.action()
	return false

func install(id: String, steps: Array) -> void:
	game.data.events["LOCAL"][id] = {"steps": steps, "result": {}}
	need(game.vm.start(id), "starts " + id)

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
	game.save_data["mainprogress"] = "010200"
	game.save_data["progress_flower1_1"] = 1001
	game.load_map("bg_jjangpu", Vector2(770, 1990))
	game.place({"target": "flower1_", "pos": [800, 1986]})
	var flower: Actor = game.actor_list("flower1_")[0]
	var start := flower.position
	var hand := Vector2(782, 1984)
	game.player.set_dir("right")
	need(game.vm.start("ev_flower1_1"), "start the original flower pickup")
	need(advance_to(func() -> bool: return game.vm.carry_wait == flower), "the actual flower event waits for flight")
	var first := flower.position
	need(first.distance_to(start.lerp(hand, 0.2)) < 0.02 and first.distance_to(hand) > 2.0 and flower.visual.visible,
		"each 60Hz tick closes 20% of the original hand distance, not a teleport")
	need(game.lookup("progress_flower1_1") == 1001, "flower pickup progress does not advance before arrival")
	need(not game.carry_flights.is_empty() and game.carry({"target": "flower1_", "action": "pick"}) == null, "a second pickup cannot replace the reserved item")
	need(advance_to(func() -> bool: return not game.vm.active()), "finish actual pickup after landing")
	need(game.carried == flower and flower.position == hand and flower.visual.flip_h and
		game.lookup("progress_flower1_1") == 1002, "exact right-facing hand point and original progress on arrival")

	game.player.position = Vector2(674, 2154)
	game.player.previous = game.player.position
	game.player.set_dir("right")
	step()
	need(flower.position == Vector2(686, 2148), "held flower follows player movement")
	game.player.set_dir("left")
	step()
	need(flower.position == Vector2(662, 2148) and not flower.visual.flip_h, "held flower changes hand side with direction")
	game.player.set_dir("right")
	step()
	need(game.vm.start("ev_flower1_2"), "start the original plant event")
	need(advance_to(func() -> bool: return game.vm.carry_wait == flower), "plant waits while the flower descends")
	var planted := Vector2(660, 2146)
	need(game.carried == null and flower.position.distance_to(Vector2(686, 2148).lerp(planted, 0.2)) < 0.02
		and game.actor_list("flower_fairy1_1").is_empty(), "the drop releases the hand without starting the planting fade early")
	need(advance_to(func() -> bool: return not game.carry_flights.has(flower)), "the authored planting coordinate is reached")
	need(flower.position == planted and game.actor_list("flower_fairy1_1").is_empty(), "lands exactly before the plant replacement is executed")
	need(advance_to(func() -> bool: return not game.vm.active()), "finish original planting, dialogue, and progress")
	need(game.actor_list("flower1_").is_empty() and not game.actor_list("flower_fairy1_1").is_empty() and
		game.lookup("progress_flower1_1") == 1003, "original flower replacement and progress remain intact")

	game.place({"target": "wateringcan2", "pos": [753, 1941]})
	game.player.position = Vector2(753, 1960)
	game.save_data["progress_wateringcan"] = 1001
	need(game.vm.start("ev_wateringcan"), "start actual pickup of full watering can")
	need(advance_to(func() -> bool: return game.vm.carry_wait != null), "full can flies as the original event waits")
	need(advance_to(func() -> bool: return not game.vm.active()), "full can event finishes")
	var can: Actor = game.carried
	need(can != null and can.actor_id == "wateringcan2" and game.lookup("progress_wateringcan") == 1002, "can pickup still advances original progress")

	need(game.vm.start("ev_wateringcan"), "start actual return of the full can")
	need(advance_to(func() -> bool: return game.vm.carry_wait == can) and game.carried == null and
		game.lookup("progress_wateringcan") == 1002, "can return waits before resetting original progress")
	need(advance_to(func() -> bool: return not game.vm.active()) and can.position == Vector2(753, 1941) and
		game.lookup("progress_wateringcan") == 1001, "real full-can drop reaches its exact original return point")
	need(game.vm.start("ev_wateringcan") and advance_to(func() -> bool: return not game.vm.active()) and game.carried == can,
		"after landing the same can can be picked up again")

	install("__carry_no_wait", [{"type": "CARRY", "mode": "drop", "pos": [730, 1970], "wait": "no"},
		{"type": "SAY", "text": "continue during flight"}])
	step()
	need(game.vm.prompt == "talk" and game.carry_flights.has(can), "explicit wait:no allows dialogue during the drop")
	need(game.carry({"action": "take", "target": "wateringcan2"}) == null, "an airborne item cannot be picked again")
	need(advance_to(func() -> bool: return not game.carry_flights.has(can)), "a parallel drop continues even during dialogue")
	need(can.position == Vector2(730, 1970) and game.carried == null, "parallel drop leaves the can at its authored coordinates")
	game.vm.abort()

	need(game.carry({"action": "pick", "target": "wateringcan2", "holder": "frog01_3"}) == null and
		game.carry({"action": "pick"}) == null, "non-player holders and targetless picks are safely ignored")
	game.place({"target": "wateringcan2", "pos": [753, 1941]})
	game.player.position = Vector2(753, 1976)
	var test_can: Actor = game.carry({"action": "pick", "target": "wateringcan2"})
	need(test_can != null and game.carry_flights.has(test_can), "map-transition fixture starts with a real item mid-flight")
	need(game.load_map("bg_pond02", Vector2(760, 416)) and game.carry_flights.is_empty() and game.carried == null,
		"map transition clears pending flight and held references")
	step()
	need(game.map_id == "bg_pond02" and game.carried == null, "an old flight cannot reappear in the next map")
	game.vm.abort()
	need(game.vm.start("ev_flower1_5_6"), "start actual chapter outro")
	need(advance_to(func() -> bool: return game.vm.carry_wait != null and is_instance_valid(game.carried) and game.carried.actor_id == "light02"),
		"actual outro waits while light02 moves into the hand")
	need(advance_to(func() -> bool: return game.carried != null and not game.carry_flights.has(game.carried)) and
		game.carried.position == game._carry_anchor(game.player.right), "light02 arrives in the moving hand before the next cutscene beats")
	print("CARRY_FLIGHT checks=", checks, " failures=", failures)
	quit(0 if failures.is_empty() else 1)

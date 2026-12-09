extends SceneTree

const Game := preload("res://game.tscn")
const Field := preload("res://runtime/legacy_data.gd")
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

func load_map(map_id: String, at: Vector2) -> void:
	if game.vm.active():
		game.vm.abort()
	need(game.load_map(map_id, at), "load original map " + map_id)

func install(id: String, steps: Array) -> void:
	game.data.events["LOCAL"][id] = {"steps": steps, "result": {}}
	need(game.vm.start(id), "start " + id)

func step() -> void:
	game._physics_process(1.0 / 60.0)

func try_leg(target: Vector2, max_frames: int, expected_slack := 0.1) -> bool:
	var outside := false
	for i in max_frames:
		step()
		if Field.terrain_layer(game.walk_mask, game.player.position) < 0:
			outside = true
		if not game.vm.active():
			break
	need(game.player.position.distance_to(target) <= expected_slack and not game.vm.active(), "arrive before the queued event continues")
	return outside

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
	var from := Vector2(368, 2256)
	var to := Vector2(560, 2320)
	load_map("bg_jjangpu", from)
	var authored: Dictionary = {}
	for row: Dictionary in game.data.event("ev_gl_demo_02")["steps"]:
		if row.get("type") == "MOVE" and row.get("loop", false):
			authored = row
	var route: PackedVector2Array = game.waypoints(authored.get("pos"))
	need(route.size() == 7 and route[2] == from and route[3] == to and not authored.has("force"), "original demo loop crosses an authored black-mask leg without an explicit force flag")
	game.vm._move_actors(authored.duplicate(true).merged({"pos": [[to.x, to.y], [560, 1984]]}, true), false)
	for i in 60:
		step()
	need(not game.player.script_walk.is_valid() and game.player.path_loop and
		absf(game.player.position.distance_to(from) - 48.0) < 0.03, "one second of the original 0.5x forced demo style travels 48 world pixels")
	var crossed := false
	for i in 207:
		step()
		crossed = crossed or Field.terrain_layer(game.walk_mask, game.player.position) < 0
	need(crossed and game.player.position.x >= to.x - 0.1, "omitted force intentionally crosses non-walkable scenery without a detour")
	game.player.clear_motion()

	var indoor_start := Vector2(354, 369)
	var indoor_end := Vector2(312, 430)
	load_map("bg_jjangpu_inside", indoor_start)
	install("__move_alias_test", [{"type": "MOVE", "target": "player", "pos": [indoor_end.x, indoor_end.y], "ignore_mask": "no", "wait": true}])
	need(not game._field_walkable(indoor_end) and not try_leg(indoor_end, 380, 5.0), "ignore_mask:no snaps an obstructed indoor destination to nearby walkable ground")

	load_map("bg_pond02", Vector2(578, 412))
	var end := Vector2(668, 412)
	install("__npc_move_nav_test", [
		{"type": "MOVE", "target": "player", "pos": [604, 412], "noclip": false, "wait": false},
		{"type": "MOVE", "target": "player", "pos": [[605, 412], [end.x, end.y]], "wait": true},
		{"type": "SAY", "text": "끝", "auto": false}])
	step()
	need(game.player.path.size() == 2 and game.player.path[0] == Vector2(604, 412) and game.player.path[1] == end, "consecutive MOVE appends a waypoint without replacing the first or duplicating colocated points")
	var entered := false
	var reached_first := false
	for i in 380:
		step()
		entered = entered or game._npc_blocker(game.player.position, 0) != null
		reached_first = reached_first or game.player.position.distance_to(Vector2(604, 412)) < 0.1
		if game.vm.prompt == "talk":
			break
	need(reached_first and not entered and game.player.position.distance_to(end) < 0.1 and game.vm.prompt == "talk", "wait holds the next dialogue until both queued mask legs have arrived")
	game.action()
	step()

	load_map("bg_jjangpu_inside", indoor_start)
	install("__move_instant_test", [{"type": "MOVE", "target": "player", "force": false, "instant": true, "pos": [indoor_end.x, indoor_end.y], "wait": true}])
	step()
	need(game.player.position == indoor_end and not game.vm.active() and not game.player.script_walk.is_valid(), "instant MOVE remains a staging teleport")
	load_map("bg_jjangpu_inside", Vector2(10, 15))
	var isolated_mask := Image.create(84, 44, false, Image.FORMAT_RGBA8)
	isolated_mask.fill(Color.BLACK)
	isolated_mask.fill_rect(Rect2i(2, 2, 15, 28), Color.WHITE)
	isolated_mask.fill_rect(Rect2i(68, 2, 15, 28), Color.WHITE)
	game.walk_mask = isolated_mask
	install("__move_unreachable_test", [
		{"type": "MOVE", "target": "player", "force": false, "pos": [74, 15], "wait": true},
		{"type": "SAY", "text": "계속"}])
	for i in 75:
		step()
		if game.vm.prompt == "talk":
			break
	need(game.vm.prompt == "talk" and game.player.position == Vector2(10, 15), "an unreachable mask path neither teleports nor leaves the event waiting indefinitely")
	print("SCRIPTED_MOVE checks=", checks, " failures=", failures)
	quit(0 if failures.is_empty() else 1)

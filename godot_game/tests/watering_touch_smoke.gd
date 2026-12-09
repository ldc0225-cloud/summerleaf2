extends SceneTree
const Game := preload("res://game.tscn")
var game
var checks := 0
var failures: Array[String] = []
var dt := 1.0 / 60.0

func _initialize() -> void:
	call_deferred("run")

func need(ok: bool, description: String) -> void:
	checks += 1
	if not ok:
		failures.append(description)
		push_error(description)

func tick() -> void:
	game._physics_process(dt)

func tap(at: Vector2) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = true
	event.position = at
	game._unhandled_input(event)

func run() -> void:
	var path := OS.get_environment("JJANG_GODOT_TEST_SAVE")
	if not path.get_file().begins_with("jjang-smoke-") or FileAccess.file_exists(path):
		quit(3)
		return
	# Match a 0.1.2 bookmark exported after planting: the key is absent.
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(JSON.stringify({"current_map":"bg_jjangpu", "player_pos":[752,1990], "mainprogress":"010200",
		"progress_flower1_1":1003, "progress_flower1_ground":1, "player_char":"summer_k"}))
	file.close()
	game = Game.instantiate()
	root.add_child(game)
	game.set_physics_process(false)
	game.vm.abort()
	game.vm.abort() # Take Continue through the real startup and load-save handlers.
	for _i in 240:
		if game.vm.prompt in ["talk", "auto"]:
			game.ui.yes.pressed.emit()
		tick()
		if not game.vm.active():
			break
	need(game.lookup("progress_wateringcan") == 1001, "old bookmark without a watering-can flag gets the full-can default")
	need(game.player.position == Vector2(752, 1990), "continue restores the original foot position outside the pickup area")
	var cans: Array = game.actor_list("wateringcan2")
	need(cans.size() == 1, "map loads the original full watering-can prop")
	var can: Variant = cans[0]
	var point: Vector2 = game._world_to_hud(can.position - Vector2(0, can.visual.texture.get_height() * 0.5))
	tap(point)
	var pending: Dictionary = {}
	for _i in 420:
		tick()
		for hint: Dictionary in game.ui.field_hints:
			if hint["event"] == "ev_wateringcan":
				pending = hint
				break
		if not pending.is_empty() and game.walk_target == null:
			break
	need(not pending.is_empty() and game.player.position.distance_to(Vector2(752, 1990)) > 20.0,
		"tap can art from below; real pathfinding reaches the in-range event icon")
	if not pending.is_empty():
		tap(pending["at"])
		need(game.vm.active() and game.vm.top_id == "ev_wateringcan", "tapping the original icon launches the pickup event")
		tick()
		need(game.carried == can and game.carry_flights.has(can) and game.lookup("progress_wateringcan") == 1001,
			"original can is airborne before the event advances pickup progress")
		for _i in 60:
			tick()
			if not game.vm.active():
				break
		need(is_instance_valid(game.carried) and game.carried.actor_id == "wateringcan2" and game.lookup("progress_wateringcan") == 1002,
			"rotated/zoomed UI is not required: one tap picks up the full can")
	print("WATER_TOUCH checks=", checks, " failures=", failures)
	game.music_stop({"fade_out": 0.0})
	game.music.stream = null
	await create_timer(0.2).timeout
	game.queue_free()
	await process_frame
	quit(0 if failures.is_empty() else 1)

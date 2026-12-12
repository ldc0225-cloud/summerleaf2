extends SceneTree

const Game := preload("res://game.tscn")
const Actor := preload("res://runtime/actor.gd")
const DT := 1.0 / 60.0
const BENCH := Vector2(528, 2128)
const EXIT := Vector2(570, 2132)
var game
var checks := 0
var errors: Array[String] = []

func _initialize() -> void:
	call_deferred("run")

func need(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		errors.append(message)
		push_error(message)

func frames(n: int) -> void:
	for _i in n:
		game._physics_process(DT)

func until(test: Callable, limit := 900) -> bool:
	for _i in limit:
		if test.call():
			return true
		frames(1)
	return false

func touch(world_point: Vector2) -> void:
	var input := InputEventMouseButton.new()
	input.button_index = MOUSE_BUTTON_LEFT
	input.pressed = true
	input.position = game._world_to_hud(world_point)
	game._unhandled_input(input)

func belongs(actor: Actor, name: String) -> bool:
	var spec: Dictionary = game.data.actor_frames(actor.actor_id, name, actor.right)
	return actor.anim_name == name and spec["frames"].has(actor.visual.texture)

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
	game.save_data["progress_status"] = "벤치 복귀 검증"
	need(game.load_map("bg_jjangpu", Vector2(540, 2128)), "load the original map at the bench event box")
	var a: Actor = game.player
	frames(1)
	need(game.ui.field_hints.any(func(hint: Dictionary) -> bool: return hint.get("event") == "ev_jjangpu_bench"), "original box has a single-tap bench hint")
	touch(Vector2(537, 2116))
	need(game.vm.top_id == "ev_jjangpu_bench" and game.vm.active(), "one touch inside the original event box starts the bench scene")
	frames(1)
	need(belongs(a, "seating") and not a.path.is_empty() and not a.right, "moving left toward the seat uses the artist's left-facing seating frames")
	need(until(func() -> bool: return a.forced_anim == "seat_idle"), "the next step waits to sit")
	need(a.position == BENCH and belongs(a, "seat_idle") and a.right and a.forced_release_stop, "seated idle faces right at the original point")
	need(until(func() -> bool: return game.vm.prompt == "talk"), "the wide shot reaches the actual bench dialogue")
	need(game.tilt < 0.5 and game.zoom < 1.05 and game.camera_target == "", "the original tilt and zoom-out frame the bench")
	touch(BENCH)
	need(until(func() -> bool: return game.vm.can_skip()), "one dialogue touch opens the hold loop")
	frames(90)
	need(game.vm.active() and a.position == BENCH and belongs(a, "seat_idle"), "the scene keeps sitting until the player touches again")
	touch(BENCH)
	var wide: Vector2 = game.camera_pos
	frames(1)
	need(game.camera_pos.distance_to(wide) < 25.0 and game.tilt < 0.5 and game.zoom < 1.05,
		"the first return frame continues the wide scene instead of snapping to the player")
	need(until(func() -> bool: return not a.path.is_empty() and a.path[-1] == EXIT), "one touch leaves the loop and starts the exit route")
	need(a.forced_anim.is_empty() and belongs(a, "jump"), "the authored jump pose replaces the sitting pose")
	need(a.ground_jump == 0.0 and a.event_hop_duration == 0.0, "a pose-only forced route does not add a physical jump")
	need(until(func() -> bool: return a.position == EXIT and not game.vm.active()), "exit reaches the original foot coordinate")
	need(belongs(a, "idle") and a.path.is_empty() and a.path_anim.is_empty(), "the bench jump pose clears and idle resumes without input")
	frames(65)
	need(belongs(a, "idle") and a.ground_jump == 0.0, "standing at the bench no longer loops the jump pose")
	need(is_equal_approx(game.zoom, 2.0) and is_equal_approx(game.tilt, 1.0) and game.camera_target == "player", "the camera returns to the regular field view")
	need(game.ui.overlay_active("progress_1"), "the existing progress prompt returns")
	var target := EXIT + Vector2(36, 0)
	touch(target)
	need(until(func() -> bool: return a.position.distance_to(EXIT) > 2.0, 120), "normal touch movement remains available")
	need(a.path_anim.is_empty() and a.anim_name != "jump" and a.ground_jump == 0.0, "ordinary touch clears the scripted pose without adding a jump button")

	var frog: Actor
	game.load_map("bg_pond02", Vector2(758, 416))
	frog = game.actors_by_key["frog01_1"]
	game.animation_step({"type": "ACTION_ANIM", "target": "frog01_1", "mode": "hold", "anim": "idle", "release": "stop"})
	game.vm._move_actors({"target": "frog01_1", "pos": [68, 416]}, false)
	need(frog.forced_anim.is_empty() and not frog.path.is_empty(), "a new unlabeled route clears the old action before assigning the path")
	game.vm._move_actors({"target": "frog01_1", "pos": [80, 416], "path_anim": "jump"}, false)
	need(frog.path == PackedVector2Array([Vector2(68, 416), Vector2(80, 416)]) and frog.path_anim.is_empty(), "queued original routes keep the current pose until a new move begins")
	game.vm._move_actors({"target": "frog01_1", "pos": [70, 416], "path_anim": "jump", "instant": true, "face": "right"}, false)
	need(frog.position == Vector2(70, 416) and frog.path.is_empty() and frog.right and belongs(frog, "jump"), "instant route applies its pose without animation movement")
	game.vm._move_actors({"target": "frog01_1", "dir": "left"}, false)
	need(frog.path_anim.is_empty() and belongs(frog, "idle") and not frog.right, "facing-only MOVE returns to the expected idle")

	# The source has a separate, genuine arc command before talking to a frog.
	game.load_map("bg_pond00", Vector2(128, 112))
	need(game.vm.start("ev_flower1_5_3"), "load the original pond approach scene")
	need(until(func() -> bool:
		return game.actor_list("frog01").any(func(f: Actor) -> bool: return f.ground_jump > 2.0), 2300), "the original ACTION_ANIM jump still lifts the frog")
	game.vm.abort()
	print("BENCH_SMOKE checks=", checks, " failures=", errors)
	game.queue_free()
	await process_frame
	await process_frame
	quit(0 if errors.is_empty() else 1)

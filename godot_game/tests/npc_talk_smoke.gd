extends SceneTree

const Game := preload("res://game.tscn")
var game
var failures: Array[String] = []
var count := 0

func _initialize() -> void:
	call_deferred("run")

func need(ok: bool, label: String) -> void:
	count += 1
	if not ok:
		failures.append(label)
		push_error(label)

func pose(at: Vector2) -> void:
	game.player.position = at
	game.player.previous = at
	game.camera_target = "player"
	game.camera_damping = 0.0
	game._update_camera(1.0 / 60.0)
	game._sync_field_hints()

func click(at: Vector2) -> void:
	var event := InputEventMouseButton.new()
	event.position = at
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = true
	game._unhandled_input(event)

func confirm() -> void:
	var event := InputEventAction.new()
	event.action = "confirm"
	event.pressed = true
	game._unhandled_input(event)

func tick(frames := 1) -> void:
	for _i in frames:
		game._physics_process(1.0 / 60.0)

func hint_for(source: Variant) -> Dictionary:
	for hint: Dictionary in game.ui.field_hints:
		if hint.get("actor") == source:
			return hint
	return {}

func body(actor: Variant) -> Vector2:
	return (actor.visual.get_global_transform() * actor.visual.get_rect().get_center()) * Vector2(game.HUD_SIZE) / Vector2(game.view.size)

func pose_outside(actor: Variant) -> Vector2:
	var spec: Dictionary = actor.authored["interact"]
	var anchor: Vector2 = game._interaction_anchor(actor, spec)
	var radius: float = game._interaction_range(actor, spec)
	for axis in [Vector2.LEFT, Vector2.RIGHT, Vector2.UP, Vector2.DOWN,
			Vector2(-1, -1).normalized(), Vector2(1, 1).normalized()]:
		var at: Vector2 = anchor + axis * (radius + 40.0)
		if not game._walkable(at):
			continue
		pose(at)
		var hud := body(actor)
		if Rect2(Vector2(10, 10), Vector2(620, 460)).has_point(hud):
			need(hint_for(actor).is_empty(), "distant fixture cannot show a nearby prompt")
			return at
	need(false, "find a visible, walkable start outside the real NPC's range")
	return game.player.position

func walk_until_talk(max_frames := 240) -> void:
	for _i in max_frames:
		tick()
		if game.vm.active():
			tick(2)
			return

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
	game.session["gamestart"] = 2
	game.session["field_boot_ready"] = 1
	game.save_data["mainprogress"] = "010200"
	game.save_data["progress_flower1_1"] = 1009
	need(game.load_map("bg_jjangpu", Vector2(880, 2270)), "load original field")
	var nachos: Variant = game.actor_list("nachos_a")[0]
	var at: Vector2 = nachos.position
	var broccoli: Variant = game.actor_list("broccoli_a")[0]
	nachos.right = true
	nachos.motion(PackedVector2Array([at + Vector2(20, 0)]), 60.0)
	broccoli.motion(PackedVector2Array([broccoli.position + Vector2(1, 0)]), 60.0)
	broccoli.event_hop(0.4, 24, false)
	pose(at + Vector2(-8, -20))
	var hint := hint_for(nachos)
	need(hint.get("event") == "ev_char_nachos_a", "original Nachos prompt is anchored to its NPC")
	click(hint.get("at", Vector2.ZERO))
	tick(3)
	need(game.vm.top_id == "ev_char_nachos_a" and game.vm.prompt == "talk" and "야구" in game.ui.copy.text,
		"tap original icon opens original dialogue")
	need(not nachos.right and nachos.position.is_equal_approx(at) and not nachos.path.is_empty(),
		"left-side start faces left and preserves the paused walk route")
	need(broccoli.path.is_empty() and broccoli.ground_jump > 0.0, "another actor's hop still advances during SAY")
	tick(32)
	need(nachos.position.is_equal_approx(at) and not nachos.right, "ordinary movement stays paused while the dialogue is held")
	confirm()
	tick(2)
	need(not game.vm.active() and nachos.position.x > at.x, "dismissal resumes ambient walk")
	nachos.clear_motion()
	nachos.roam_clock = 30.0
	pose(nachos.position + Vector2(8, -20))
	nachos.right = false
	click(game._world_to_hud(nachos.position + Vector2(0, -12)))
	tick()
	need(game.vm.top_id == "ev_char_nachos_a" and game.vm.prompt == "talk" and nachos.right, "right-side sprite tap faces right")
	confirm()
	tick()
	nachos.authored["interact"]["face_player_on_talk"] = false
	nachos.right = false
	confirm()
	tick()
	need(game.vm.top_id == "ev_char_nachos_a" and game.vm.prompt == "talk" and not nachos.right,
		"confirm respects the instance opt-out")
	confirm()
	tick()
	nachos.authored["interact"].erase("face_player_on_talk")
	nachos.right = false
	confirm()
	tick()
	need(game.vm.prompt == "talk" and nachos.right, "omitted face setting defaults on")
	confirm()
	tick()

	hint = hint_for(nachos)
	nachos.right = false
	game.player.position = nachos.position + Vector2(28, -20)
	click(hint.get("at", Vector2.ZERO))
	need(not game.vm.active() and not nachos.right, "a stale prompt cannot bypass current interaction range")
	pose(nachos.position + Vector2(8, -20))
	hint = hint_for(nachos)
	nachos.modulate.a = 0.0
	click(hint.get("at", Vector2.ZERO))
	need(not game.vm.active(), "invisible actor cannot be opened via stale icon")
	nachos.modulate.a = 1.0
	var spec: Dictionary = nachos.authored["interact"]
	spec["bindings"] = [{"event_id": "ev_char_broccoli_a", "priority": 200}, {"event_id": "ev_char_nachos_a", "priority": 100},
		{"event_id": "ev_char_fairy1", "priority": 0, "condition": "progress_flower1_1==1008"}]
	game._sync_field_hints()
	need(hint_for(nachos).get("event") == "ev_char_nachos_a", "matches original binding priority and condition order")
	spec.erase("bindings")
	spec["event_id"] = "ev_char_nachos_a"
	spec["when"] = "progress_flower1_1==1009"
	game._sync_field_hints()
	need(hint_for(nachos).get("event") == "ev_char_nachos_a", "authored shorthand binding is usable")

	need(game.load_map("bg_pond02", Vector2(70, 416)), "loads real pond map")
	var frog: Variant = game.actor_list("frog01_1")[0]
	var other_frog: Variant = game.actor_list("frog01_2")[0]
	var lines := ["이 길을 따라", "평화를 되찾아", "당했구나"]
	for outcome in [0, 1, 2]:
		game.save_data["progress_bullfrog_win"] = outcome
		frog.right = false
		other_frog.right = false
		pose(frog.position + Vector2(8, 0))
		click(hint_for(frog).get("at", Vector2.ZERO))
		tick()
		need(game.vm.top_id == "ev_char_frog01_1" and game.vm.prompt == "talk" and lines[outcome] in game.ui.copy.text,
			"pond talk matches original outcome %s" % outcome)
		need(frog.right and not other_frog.right, "only selected frog instance turns for outcome %s" % outcome)
		confirm()
		tick()
		need(not game.vm.active(), "pond talk has no extra branch for outcome %s" % outcome)

	# A distant touch goes through the field input path, the authored walking
	# mask and movement updates, rather than manually placing the player.
	frog.roam_mode = ""
	frog.clear_motion()
	game.save_data["progress_bullfrog_win"] = 0
	var initial := pose_outside(frog)
	click(body(frog))
	need(game.approach_actor == frog and not game.vm.active() and game.player.position == initial,
		"one distant body tap queues the approached frog, without opening or teleporting")
	walk_until_talk()
	need(game.vm.top_id == "ev_char_frog01_1" and game.vm.prompt == "talk" and "이 길을 따라" in game.ui.copy.text,
		"walking into range starts the real dialogue without a second tap")
	need(game.player.position.distance_to(initial) >= 37.0 and game._walkable(game.player.position),
		"player actually crosses the map along walkable terrain")
	need(game.approach_actor == null and game.walk_target == null, "dialogue clears the queued action and movement")
	confirm()
	tick()

	var live_spec: Dictionary = frog.authored["interact"]
	var original: Dictionary = live_spec.duplicate(true)
	live_spec.clear()
	live_spec.merge({"enabled": true, "range": original["range"],
		"bindings": [{"event_id": "ev_char_frog01_1", "condition": "progress_bullfrog_win==0"},
		{"event_id": "ev_char_nachos_a", "condition": "progress_bullfrog_win==1"}]})
	pose_outside(frog)
	click(body(frog))
	need(game.approach_actor == frog, "queues a target before a binding changes")
	game.save_data["progress_bullfrog_win"] = 1
	walk_until_talk()
	need(game.vm.top_id == "ev_char_nachos_a" and game.vm.prompt == "talk", "reselects the currently eligible binding at arrival")
	confirm()
	tick()

	game.save_data["progress_bullfrog_win"] = 0
	pose_outside(frog)
	click(body(frog))
	game.save_data["progress_bullfrog_win"] = 2
	walk_until_talk()
	need(not game.vm.active() and game.approach_actor == null, "a condition that becomes false cannot fire")
	live_spec.clear()
	live_spec.merge(original)

	initial = pose_outside(frog)
	click(body(frog))
	tick(5)
	click(game._world_to_hud(initial))
	walk_until_talk()
	need(not game.vm.active() and game.approach_actor == null, "a second ground tap cancels the old target")

	pose_outside(frog)
	click(body(frog))
	frog.visible = false
	tick()
	need(not game.vm.active() and game.approach_actor == null and game.walk_target == null,
		"a hidden target cancels both the action and its route")
	frog.visible = true

	pose_outside(frog)
	click(body(frog))
	Input.action_press("go_right")
	tick()
	Input.action_release("go_right")
	need(game.approach_actor == null and game.walk_target == null, "directional input clears the original target")

	pose_outside(frog)
	var old_mask: Image = game.walk_mask
	game.walk_mask = Image.create(old_mask.get_width(), old_mask.get_height(), false, Image.FORMAT_RGB8)
	game.walk_mask.fill(Color.BLACK)
	click(body(frog))
	need(game.approach_actor == null and not game.vm.active(), "an entirely blocked mask cannot start an approach")
	game.walk_mask = old_mask

	# No change to the one-touch input path when the world projection changes.
	game.tilt = 0.64
	game.tilt_goal = 0.64
	game.shear = 17.0
	game.shear_goal = 17.0
	pose_outside(frog)
	click(body(frog))
	need(game.approach_actor == frog, "projected sprite hit uses its actual tilted and sheared position")
	walk_until_talk()
	need(game.vm.top_id == "ev_char_frog01_1", "distant tilted sprite opens the same authored dialogue")
	confirm()
	tick()

	game.tilt = 1.0
	game.tilt_goal = 1.0
	game.shear = 0.0
	game.shear_goal = 0.0
	pose_outside(frog)
	click(body(frog))
	need(game.approach_actor == frog, "queues the actor on the original map")
	need(game.load_map("bg_jjangpu", Vector2(880, 2270)), "switches map during approach")
	tick()
	need(game.approach_actor == null and game.walk_target == null and not game.vm.active(),
		"map changes never fire the old target")

	print("NPC_TALK_SMOKE checks=", count, " failures=", failures)
	game.queue_free()
	await process_frame
	await process_frame
	quit(0 if failures.is_empty() else 1)

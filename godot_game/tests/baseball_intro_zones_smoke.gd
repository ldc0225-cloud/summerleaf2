extends SceneTree
const Game := preload("res://game.tscn")
const BB := preload("res://runtime/baseball.gd")
const Rules := preload("res://runtime/baseball_rules.gd")
const Kid := preload("res://runtime/actor.gd")
const DT := 1.0 / 60.0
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
	for tween in get_processed_tweens():
		tween.pause()
		tween.custom_step(DT)
	if game.vm.prompt in ["choice", "talk"]:
		game.vm.confirm(true)
	game._physics_process(DT)

func capture(path: String) -> void:
	if path.is_empty():
		return
	await process_frame
	await RenderingServer.frame_post_draw
	need(root.get_texture().get_image().save_png(path) == OK, "captures screen: " + path.get_file())

func run() -> void:
	var save := OS.get_environment("JJANG_GODOT_TEST_SAVE")
	if not save.get_file().begins_with("jjang-smoke-"):
		quit(3)
		return
	game = Game.instantiate()
	root.add_child(game)
	game.set_physics_process(false)
	game.set_music_enabled(false)
	need(game.vm.top_id == "ev_baseball_enter" and game.vm.active(), "authored baseball entrance runs")
	var shots := OS.get_environment("JJANG_BASEBALL_STAGE_SHOTS")
	var visible_group := false
	var started_left := false
	var reached_right := false
	var cast: Array[Kid] = []
	var captured := false
	var pose_positions := {}
	for _i in 1800:
		step()
		if game.ui.overlay_active("BB_TITLE_1"):
			cast = game.actor_list("player,bb_title_kid1,bb_title_kid2,bb_title_kid3,bb_title_kid4,bb_title_kid5")
			var speeds: Array[float] = []
			var unique := {}
			var inside := 0
			var right := 0
			for runner in cast:
				unique[runner.actor_id] = true
				if runner.visible and not runner.path.is_empty() and not speeds.has(runner.path_speed):
					speeds.append(runner.path_speed)
				var hud: Vector2 = game._world_to_hud(runner.position)
				if runner.visible and hud.x > 12.0 and hud.x < 308.0 and hud.y > 190.0:
					inside += 1
				if hud.x > 330.0:
					right += 1
			if not started_left and speeds.size() == 6:
				started_left = unique.size() == 6 and cast.all(func(actor: Kid) -> bool: return game._world_to_hud(actor.origin).x < 0.0)
			if inside == 6 and speeds.size() == 6 and not visible_group:
				visible_group = unique.size() == 6 and cast.all(func(actor: Kid) -> bool: return actor.anim_name == "run")
				for actor in cast:
					pose_positions[actor] = actor.position.x
			elif inside == 6 and visible_group and not captured and cast.all(func(actor: Kid) -> bool: return actor.position.x - pose_positions[actor] > 48.0):
				captured = true
				if not shots.is_empty():
					await capture(shots.path_join("baseball-children-title.png"))
			reached_right = reached_right or right == 6
		if is_instance_valid(game.baseball) and not game.vm.active():
			break
		if not game.vm.active() and game.map_id == "bg_baseball1" and game.preview_mode:
			# Preview intentionally does not auto-trigger general field events;
			# run uses the same contact event via the real painted box below.
			game._trigger_in_range(false)
	need(started_left and visible_group and reached_right, "six unique kids run left-to-right at six close speeds during the real title")
	need(game.actor_list("bb_title_kid1,bb_title_kid2,bb_title_kid3,bb_title_kid4,bb_title_kid5").is_empty(), "cutscene extras do not join the match")
	need(is_instance_valid(game.baseball), "the title proceeds to the baseball menu")
	if not is_instance_valid(game.baseball):
		quit(1)
		return
	var b: BB = game.baseball
	b.start_match()
	var changed := PackedInt32Array()
	changed.resize(5)
	var visited_mask := 0
	var max_step := 0.0
	for _i in 950:
		if b.state != BB.State.INTRO:
			break
		var slot := mini(4, b.tour_index)
		var before: Vector2 = game.camera_pos
		step()
		var distance: float = before.distance_to(game.camera_pos)
		max_step = maxf(max_step, distance)
		if distance > 0.05:
			changed[slot] += 1
		if b.tour_index < 4 and absf(game.zoom - 0.75) <= 0.01 and game.camera_pos.distance_to(b.tour_to) < 0.6:
			visited_mask |= 1 << b.tour_index
	need(visited_mask == 0b1111 and changed[1] >= 25 and changed[2] >= 25 and changed[3] >= 25 and max_step < 22.0, "all four locations are presented through smooth multi-frame pans")
	need(b.state == BB.State.AIM and is_equal_approx(game.zoom, 2.0) and game.camera_pos.distance_to(b.rules.camera) <= 1.0, "returns smoothly to the normal batting camera")
	need(b.zone_draw.size() == 7, "seven authored zone paintings are present")

	# A first bounce inside a trap still counts when a fielder catches it outside.
	var defender: Kid = b.fielders.keys()[0]
	var touchdown := Vector2(1080, 408)
	var outside := Vector2(1130, 408)
	begin_arc(b, touchdown)
	step()
	need(b.state == BB.State.BOUNCE and b.ball_at == touchdown and b.landing_flash > 0.0
		and b.landing_result.get("zone_at") == touchdown, "red trap activates at first ground contact")
	defender.position = outside + Vector2(8, 0)
	b.ball_at = outside
	b.ball_h = 0.0
	b.chasers.assign([defender])
	b.chase_elapsed = 2.0
	need(b._tick_fielders(DT), "fielder picks up the ball outside the zone")
	for _i in 45:
		step()
		if b.state == BB.State.RESULT:
			break
	need(b.state == BB.State.RESULT and b.last.get("zone_at") == touchdown and b.last.get("label") == "-50미터", "catch cannot change the first landing penalty")
	var unmodified := b.rules.plate.distance_to(touchdown) / b.rules.num("px_per_meter")
	need(is_equal_approx(b.last.get("meters", -1.0), unmodified - 50.0), "exactly 50 meters are removed")

	begin_arc(b, outside)
	step()
	need(b.landing_flash == 0.0 and not b.landing_result.has("zone_at"), "a new ball starts with no stale marker or penalty")
	b.ground_from = touchdown
	b.ground_dir = Vector2.RIGHT
	b.bounce_dist = 0.0
	b.roll_dist = 0.0
	b.chasers.clear()
	b.chase_elapsed = 2.0
	b.enter(BB.State.ROLL)
	step()
	need(b.state == BB.State.RESULT and not b.last.has("zone_at") and b.last["label"] == "", "a ball that rolls into the trap is not penalized")

	for zone: Array in [[Vector2(640,248), "×2", 2.0], [Vector2(720,568), "+50미터", 1.0]]:
		begin_arc(b, zone[0])
		step()
		var chosen: Dictionary = b.landing_result
		b.ball_at = Vector2(500, 450)
		b.tally()
		var base: float = b.rules.plate.distance_to(zone[0]) / b.rules.num("px_per_meter")
		var expected: float = base * float(zone[2]) + (50.0 if zone[1] == "+50미터" else 0.0)
		need(b.last == chosen and b.last["label"] == zone[1] and is_equal_approx(b.last["meters"], expected), "first contact applies " + str(zone[1]))
	b.aim()
	b.input()
	b.marker = 0.63
	b.input()
	need(b.plan["kind"] == Rules.Swing.POP_FOUL, "red power meter band creates a foul swing")
	for _i in 500:
		step()
		if b.state == BB.State.RESULT:
			break
	need(b.state == BB.State.RESULT and b.last["is_foul"] and b.last["meters"] == 0.0, "red band produces a live zero-point foul")
	if not shots.is_empty():
		await capture(shots.path_join("baseball-result-foul.png"))
		b.last["is_foul"] = false
		b.last["is_home_run"] = true
		game.ui.baseball_hud.queue_redraw()
		await capture(shots.path_join("baseball-result-homer.png"))
	# Test an artist-supplied texture as well as the current ellipse markers.
	var obj: Dictionary
	for marker: Dictionary in game.data.maps["bg_baseball1"]["objects"]:
		if marker["name"] == "bbzone_x2":
			obj = marker
			break
	obj["baseball_zone"]["render"] = "sprite"
	obj["path"] = game.data.objects["ball1"]["path"]
	var art_rules := Rules.new()
	need(art_rules.configure(game.data, "bg_baseball1") and art_rules.zones[0].has("texture"), "a configured sprite zone loads its image instead of vanishing")
	var image_zone: Dictionary = art_rules.zones[0]
	var area := Rect2(image_zone["rect"])
	need(art_rules.zone_at(area.get_center()).get("label") == "×2" and art_rules.zone_at(area.end + Vector2(2,2)).is_empty(),
		"sprite zone uses precisely the drawn rectangle for scoring")
	print("BASEBALL_STAGE checks=%d failures=%s" % [checks, failures])
	game.queue_free()
	await process_frame
	quit(0 if failures.is_empty() else 1)

func begin_arc(b: BB, at: Vector2) -> void:
	b.aim()
	b.plan = {"kind": Rules.Swing.NORMAL, "is_foul": false, "is_home_run": false, "land_xy": at,
		"ground_angle_deg": 0.0, "carry_px": 300.0, "fence_hit": false, "seconds": DT, "peak": 20.0}
	b._ground_setup()
	b.enter(BB.State.ARC)

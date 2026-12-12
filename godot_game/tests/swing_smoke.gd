extends SceneTree

const Game := preload("res://game.tscn")
const Ride := preload("res://runtime/swing_ride.gd")
var game
var checks := 0
var failed: Array[String] = []

func _initialize() -> void:
	call_deferred("run")

func need(ok: bool, title: String) -> bool:
	checks += 1
	if not ok:
		failed.append(title)
		push_error(title)
	return ok

func step(n: int) -> void:
	for _i in n:
		game._physics_process(1.0 / 60.0)

func press(is_down: bool, pointer := false) -> void:
	var event: InputEvent
	if pointer:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		event = e
	else:
		var e := InputEventJoypadButton.new()
		e.button_index = JOY_BUTTON_A
		event = e
	event.pressed = is_down
	if is_down:
		game._unhandled_input(event)
	else:
		# An owned release is valid even when it crosses a visible button.
		game._input(event)

func enter_ride() -> bool:
	game.player.position = Vector2(810, 1908)
	game.prior_zones.clear()
	game.action()
	step(18)
	return need(game.swing.state == Ride.State.RIDE and game.ui.swing_exit.visible, "original swing zone reaches mounted ride")

func swing_points() -> PackedVector2Array:
	var ride: Ride = game.swing
	return PackedVector2Array([
		game.world.transform * ride.lifted_point(ride.anchor, ride.val("SWING_A_HEIGHT")),
		game.world.transform * ride.lifted_point(ride.seat, ride.seat_height),
	])

func check_projection() -> void:
	var ride: Ride = game.swing
	var saved_clock := ride.clock
	ride.clock = ride.val("SWING_DAMP_TAU_SEC") * 20.0
	ride.update_seat()
	var flat_points := swing_points()
	var ground: Vector2 = game.world.transform * ride.anchor
	var xf: Transform2D = game.world.transform
	var old_top := xf * (ride.anchor - Vector2(0, ride.val("SWING_A_HEIGHT")))
	var old_bottom := xf * (ride.seat - Vector2(0, ride.seat_height))
	need(absf(old_top.x - old_bottom.x) > 6.0, "authored field shear reproduces original slanted Godot ropes")
	need(is_equal_approx(flat_points[0].x, ground.x) and is_equal_approx(flat_points[1].x, ground.x),
		"at rest both ropes are upright while the map stays sheared")
	need(is_equal_approx(flat_points[1].y - flat_points[0].y, 50.0 * xf.x.x), "at rest uses original 50 world-pixel rope drop")

	var original_tilt: float = game.tilt
	var original_reverse: bool = game.shear_reverse
	var original_zoom: float = game.zoom
	game.tilt = 0.4
	game.shear_reverse = true
	game.zoom = 1.0
	game._project_world()
	var tilted_points := swing_points()
	xf = game.world.transform
	need(xf.y.x > 0.0 and is_equal_approx(tilted_points[0].x, tilted_points[1].x),
		"changing shear direction, compression and zoom refreshes a stationary swing")
	need(is_equal_approx(tilted_points[1].y - tilted_points[0].y, 50.0 * xf.x.x), "compression does not squash rope drop")

	for front in [true, false]:
		ride.clock = 0.0 if front else 0.5 / ride.val("SWING_HZ")
		ride.update_seat()
		var points := swing_points()
		var ground_delta := xf.basis_xform(ride.seat - ride.anchor)
		need(absf(ground_delta.x) > 1.0 and absf((points[1].x - points[0].x) - ground_delta.x) < 0.001,
			"horizontal displacement is only projected physical depth (front=%s)" % front)
		var rider_visual := xf * ride.lifted_point(ride.seat, ride.seat_height + ride.val("SWING_RIDE_SEAT_HEIGHT_OFFSET_PX"))
		need(is_equal_approx(rider_visual.x, points[1].x), "seat and rider share a horizontal center (front=%s)" % front)

	game.tilt = original_tilt
	game.shear_reverse = original_reverse
	game.zoom = original_zoom
	game._project_world()
	ride.clock = saved_clock
	ride.update_seat()

func rendered_rope_is_vertical(frame: Image) -> bool:
	var samples := swing_points()
	var gap: float = 10.0 * game.world.transform.x.x
	for side: float in [-1.0, 1.0]:
		var x := roundi(samples[0].x + side * gap)
		var rows := 0
		var y0 := roundi(samples[0].y) + 6
		var y1 := roundi(samples[1].y) - 15
		if y0 < 0 or y1 >= frame.get_height() or y0 >= y1 or x < 2 or x >= frame.get_width() - 2:
			return false
		for y in range(y0, y1):
			for dx in range(-1, 2):
				var pixel := frame.get_pixel(x + dx, y)
				if pixel.r > 0.98 and pixel.g < 0.02 and pixel.b < 0.02:
					rows += 1
					break
		if rows < 0.82 * (y1 - y0):
			return false
	return true

func check_cue(expected: Ride.Cue, key: String) -> void:
	var guide = game.ui.swing_guide
	need(guide.stage == expected and guide.visible and guide.get_parent() == game.ui, key + " uses a screen-space guide")
	need(guide.z_index < game.ui.swing_caption.z_index and guide.z_index < game.ui.swing_exit.z_index,
		"caption and exit stay above " + key)

func guide_shot(stage_name: String) -> void:
	var directory := OS.get_environment("JJANG_SWING_GUIDE_SHOTS")
	if directory.is_empty():
		return
	await process_frame
	await RenderingServer.frame_post_draw
	var frame := root.get_texture().get_image()
	need(frame != null and frame.save_png(directory.path_join("swing-" + stage_name + ".png")) == OK,
		"renders " + stage_name + " over the map")

func run() -> void:
	var save := OS.get_environment("JJANG_GODOT_TEST_SAVE")
	if save.is_empty() or not save.get_file().begins_with("jjang-smoke-"):
		quit(3)
		return
	game = Game.instantiate()
	root.add_child(game)
	game.set_physics_process(false)
	game.startup_phase = 2
	game.vm.abort()
	game.ui.set_fade(0.0, 0.0)
	game.session["gamestart"] = 2
	game.session["field_boot_ready"] = 1
	game.save_data["mainprogress"] = "010200"
	game.save_data["progress_flower1_1"] = 1009
	game.load_map("bg_jjangpu", Vector2(810,1908))
	need(is_instance_valid(game.swing) and game.swing.poses[0] != null and not game.swing.active(), "original seat art is visible when idle")
	check_projection()
	game.place({"target":"dani_k","pos":[810,1895]})
	game.follow({"follower":"dani_k","leader":"player"},true)
	var ride_step: Dictionary = game.data.event("ev_jjangpu_swing")["steps"][0]
	ride_step["win_flag"] = "progress_swing_story"
	# Use an actual carryable object and the authored swing interaction.
	game.place({"target":"wateringcan2", "pos":[828,1908]})
	var can = game.carry({"target":"wateringcan2", "action":"pick"})
	need(is_instance_valid(can) and game.carried == can, "the player picks up a real watering can")
	step(25)
	game.prior_zones.clear()
	var before: Vector2 = game.player.position
	game.action()
	step(1)
	need(not game.vm.active() and not game.swing.active() and game.carried == can and game.player.position == before,
		"confirming the swing with a watering can does not mount, move or drop it")
	need(game.ui.tip.text == "물건을 먼저 내려놓자!", "a short hint explains what to do")
	need(game.carry({"action":"put", "pos":[860,1880]}) == can, "the usual put-down action still works")
	step(25)
	if not enter_ride():
		quit(1)
		return
	need(game.ui.tip.text.is_empty(), "the carry warning clears on a successful retry")
	need(not game.actor_list("dani_k")[0].visible and not game.write_save(), "riding suppresses followers and saves")
	need(game.player.height_offset >= 10.0, "mounted character uses the seat height")
	check_cue(Ride.Cue.PUMP, "rapid taps")
	need(game.ui.swing_caption.text.is_empty(), "there is no instruction text or power gauge while riding")
	await guide_shot("pump")
	step(235)
	need(game.lookup("progress_swing_story", 0) == 0, "ordinary dismount does not advance the story")
	need(not game.swing.active() and game.player.height_offset == 0.0, "without pumping, automatically dismounts")
	if not enter_ride():
		quit(1)
		return
	for i in 38:
		press(true, i % 2 == 0)
		press(false, i % 2 == 0)
		step(6)
		if game.swing.power >= 0.96:
			break
	need(game.swing.power >= 0.75, "alternating pointer and joypad taps gain power")
	for _i in 105:
		if game.swing.jump_ready():
			break
		step(1)
	need(game.swing.jump_ready(), "back peak opens the existing hold window")
	check_cue(Ride.Cue.PRESS, "back peak press")
	await guide_shot("press")
	press(true, true)
	step(4)
	press(false, true)
	need(game.swing.state == Ride.State.RIDE and game.swing.press_at < 0, "short hold counts as a pump, not a jump")
	for _i in 125:
		if game.swing.jump_ready():
			break
		if _i % 7 == 0:
			press(true)
			press(false)
		step(1)
	press(true)
	need(game.swing.press_at >= 0.0, "hold at back peak starts timed jump")
	step(1)
	check_cue(Ride.Cue.HOLD, "keep holding")
	var initial_progress: float = game.ui.swing_guide.progress
	step(7)
	need(game.ui.swing_guide.progress > initial_progress and game.ui.swing_guide.progress < 1.0,
		"arrow extends while holding, before the front peak")
	await guide_shot("hold")
	for _i in 110:
		if game.swing.depth_ratio >= 0.98:
			break
		step(1)
	check_cue(Ride.Cue.RELEASE, "front peak release")
	need(is_equal_approx(game.ui.swing_guide.progress, 1.0), "release appears at the full arrow tip")
	await guide_shot("release")
	press(false)
	need(game.swing.state == Ride.State.JUMP and game.swing.jump_level >= 1 and game.swing.jump_level <= 10, "front release sends the rider into a graded jump")
	step(1)
	need(not game.ui.swing_guide.visible and game.ui.swing_caption.text == "점프!", "guide disappears when the released swing becomes a jump")
	var destination: Vector2 = game.swing.to
	need(game.lookup("progress_swing_story", 0) == 0, "jump has not completed in midair")
	step(35)
	need(game.lookup("progress_swing_story", 0) == 1, "the authored story flag is recorded on landing")
	need(not game.swing.active() and game.player.position == destination and game.player.ground_jump == 0, "lands on the walkable field")
	need(game.actor_list("dani_k")[0].visible and game.actor_list("dani_k")[0].following == game.player, "party rejoins without changing the roster")
	if not enter_ride():
		quit(1)
		return
	var shot := OS.get_environment("JJANG_SWING_SCREENSHOT")
	if not shot.is_empty():
		await RenderingServer.frame_post_draw
		var world_frame: Image = game.view.get_texture().get_image()
		need(world_frame != null and rendered_rope_is_vertical(world_frame), "both rendered red ropes stay in straight vertical columns")
		var frame := root.get_texture().get_image()
		need(frame != null and frame.save_png(shot) == OK, "rendered original swing and HUD")
	game.save_data.erase("progress_swing_story")
	var ride: Ride = game.swing
	var guide = game.ui.swing_guide
	var period := 1.0 / ride.val("SWING_HZ")
	# The hints must never expand the original press/release windows or
	# reset a held input. Only the drawing disappears after a missed peak.
	ride.power = 1.0
	ride.clock = period * 0.5 - 0.24
	step(1)
	need(not ride.jump_ready() and guide.stage == Ride.Cue.WAIT_BACK, "no hold cue outside the original rear window")
	for _i in 32:
		step(1)
		if guide.stage == Ride.Cue.PRESS:
			break
	need(guide.stage == Ride.Cue.PRESS and ride.jump_ready(), "rear cue uses the actual ready signal")
	for _i in 32:
		step(1)
		if not ride.jump_ready():
			break
	need(not ride.jump_ready() and guide.fading_stage == Ride.Cue.PRESS and guide.fade_alpha > 0.9,
		"rear prompt starts fading when no press arrives")
	step(20)
	need(guide.fade_alpha == 0.0, "unused rear guide fades out completely")
	ride.power = 1.0
	ride.clock = period * 1.5
	step(1)
	press(true, true)
	var original_press: float = ride.press_at
	for _i in 65:
		step(1)
		if guide.fading_stage == Ride.Cue.RELEASE:
			break
	need(original_press >= 0.0 and ride.press_at == original_press and guide.fading_stage == Ride.Cue.RELEASE,
		"a missed forward peak fades the guide without touching the held press")
	step(9)
	need(guide.fade_alpha > 0.0 and guide.fade_alpha < 1.0, "missed hint fades rather than blinking out")
	await guide_shot("missed")
	step(12)
	need(not guide.visible and guide.fade_alpha == 0.0 and ride.press_at == original_press,
		"all timing marks disappear but the original hold is still tracked")
	press(false, true)
	need(ride.state == Ride.State.RIDE and not ride.landed_jump, "the original release rules still reject the missed timing")
	# Debug tilt/shear take effect only in free roam, but should ease back in
	# instead of replacing the riding view in a single frame.
	game.debug_panel.tilt_mode = 2
	game.debug_panel.shear_mode = 1
	game.swing.power = 0.9
	step(12)
	var seat_start: Vector2 = game.player.position
	game.ui.swing_exit.pressed.emit()
	need(game.swing.state == Ride.State.DISMOUNT and game.player.position == seat_start, "cancel begins a dismount instead of teleporting to the bank")
	step(1)
	need(game.player.position.distance_to(seat_start) < 5.0, "the first dismount frame is continuous")
	for _i in 30:
		if not game.swing.active():
			break
		step(1)
	need(game.lookup("progress_swing_story", 0) == 0, "cancelling does not advance the story")
	need(not game.swing.active() and not game.ui.swing_exit.visible and game.player.position == Vector2(810,1908), "cancel restores the field entry position")
	need(game.last_tilt > 0.95 and game.debug_camera_weight < 0.1, "field debug override starts from the riding projection")
	step(10)
	need(game.last_tilt < 0.9 and game.last_tilt > 0.55, "field debug tilt blends during the return")
	step(20)
	need(is_equal_approx(game.last_tilt, 0.5) and is_zero_approx(game.world.transform.y.x),
		"both requested debug axes resume without changing authored goals")
	print("SWING_SMOKE checks=", checks, " failures=", failed)
	game.queue_free()
	await process_frame
	await process_frame
	quit(0 if failed.is_empty() else 1)

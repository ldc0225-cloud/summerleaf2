extends SceneTree

const GameScene := preload("res://game.tscn")
const Legacy := preload("res://runtime/legacy_data.gd")
var game
var assertions := 0
var failures: Array[String] = []

func _initialize() -> void:
	call_deferred("run")

func need(outcome: bool, label: String) -> void:
	assertions += 1
	if not outcome:
		failures.append(label)
		push_error("Smoke failed: " + label)

func ticks(count: int) -> void:
	for _i in count:
		await physics_frame

func capture(name: String) -> void:
	var folder := OS.get_environment("JJANG_GODOT_SCREENSHOTS")
	if folder.is_empty():
		return
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	if img == null or img.is_empty():
		need(false, "rendered screenshot exists: " + name)
		return
	var unique := {}
	for y in range(0, img.get_height(), 22):
		for x in range(0, img.get_width(), 22):
			unique[img.get_pixel(x, y)] = true
	need(unique.size() > 15, "nonblank rendered screenshot: " + name)
	need(img.save_png(folder.path_join(name + ".png")) == OK, "saved screenshot: " + name)

func visible_world_width() -> float:
	return float(game.view.size.x) / game.world.transform.x.x

func check_zoom() -> void:
	var center := Vector2(160.0, 120.0)
	var probe := Vector2(220.0, 120.0)
	game.set_zoom({"on": false, "duration_sec": 0.0})
	game._update_camera(0.0)
	need(game.view.size == Vector2i(640, 480) and is_equal_approx(visible_world_width(), 640.0), "zoom off uses the 640×480 wide view")
	need(is_equal_approx(game.screen_to_world(probe).x - game.screen_to_world(center).x, 120.0), "wide view inverts pointer coordinates")
	game.set_zoom({"val": 2.0, "duration_sec": 1.0})
	game._update_camera(0.5)
	need(is_equal_approx(game.zoom, 1.5) and game.view.size.x == 640, "authored zoom duration interpolates linearly")
	game._update_camera(0.5)
	need(game.view.size == Vector2i(320, 240) and is_equal_approx(visible_world_width(), 320.0), "2× uses matching low-resolution framing")
	need(is_equal_approx(game.screen_to_world(probe).x - game.screen_to_world(center).x, 60.0), "field view inverts pointer coordinates")
	game.set_zoom({"val": 8.0, "strength": 0.2, "duration_sec": 0.0})
	game._update_camera(0.0)
	need(is_equal_approx(visible_world_width(), 80.0), "direct cinematic 8× overrides slider strength")
	game.set_zoom({"target": "player", "strength": 0.7, "duration_sec": 0.0})
	need(is_equal_approx(game.zoom, 8.0) and is_equal_approx(game.player.event_zoom, 0.7), "targeted zoom scales only the actor")
	game.player.end_event_zoom(true)
	need(is_equal_approx(game.player.event_zoom, 1.0), "temporary actor scaling clears on event end")
	game.set_zoom({"val": 2.0, "duration_sec": 0.0})
	game._update_camera(0.0)

func run() -> void:
	var test_save := OS.get_environment("JJANG_GODOT_TEST_SAVE")
	if test_save.is_empty() or not test_save.get_file().begins_with("jjang-smoke-"):
		push_error("Set JJANG_GODOT_TEST_SAVE to an isolated jjang-smoke-* file.")
		quit(3)
		return
	game = GameScene.instantiate()
	root.add_child(game)
	need(game.options_button.visible, "test settings are available before the intro")
	game.options_button.pressed.emit()
	need(game.paused and game.ui.options.visible, "settings pause the intro")
	game.ui.smooth_btn.button_pressed = true
	game.ui.record_button.pressed.emit()
	need(game.perf.active, "the intro can be recorded from the settings UI")
	game.ui.toggle_options()
	need(not game.paused and game.output.texture_filter == CanvasItem.TEXTURE_FILTER_LINEAR, "intro resumes with smooth output")
	await ticks(150)
	need(game.map_id == "bg_jjangpu", "intro reaches the actual editor map")
	need(game.vm.top_id == "ev_gl_demo_02" and game.vm.active(), "actual demo event starts")
	need(game.actor_nodes.size() == 245, "236 map props + 2 NPC + player + 6 intro actors")
	need(is_equal_approx(visible_world_width(), 320.0), "authored 2× intro does not zoom the 320 view again")
	need(game.props.y_sort_enabled and game.player.get_parent() == game.props, "props and player share foot Y-sort group")
	var animated_intro := 0
	for actor in game.actor_nodes:
		if not actor.is_prop and game.data.actor_frames(actor.actor_id, "walk", false)["frames"].size() > 1:
			animated_intro += 1
	need(animated_intro >= 7, "intro walk animations resolve to ordered multi-frame textures")
	if OS.has_environment("JJANG_GODOT_REQUIRE_PACK"):
		need(game.data.root == "res://content" and not game.data.manifest.is_empty(), "uses packaged editor data and animation manifest")
	var followed := 0
	var moved := 0
	var captured := false
	for i in 780:
		await physics_frame
		for actor in game.actor_nodes:
			if actor.following == game.player:
				followed = maxi(followed, 1)
				if actor.position.distance_to(actor.origin) > 8.0:
					moved = maxi(moved, 1)
		if i == 225:
			await capture("jjang-godot-intro")
			captured = true
		if game.vm.can_skip():
			game.action()
			break
	need(followed > 0 and moved > 0 and captured, "real intro waypoints and followers move")
	await ticks(300)
	need(game.startup_phase == 15, "intro exits to character selection")
	need(game.ui.selector.visible, "character picker appears")
	game.ui._select("summer_k")
	await ticks(48)
	need(game.startup_phase == 2 and game.player.actor_id == "summer_k", "selection spawns player")
	var seen_dialog := false
	for i in 2200:
		await physics_frame
		if game.vm.prompt == "talk" or game.vm.prompt == "auto":
			seen_dialog = seen_dialog or game.ui.dialog.visible
			game.action()
		if game.save_data.get("mainprogress", "") == "010200" and not game.vm.active():
			break
	need(seen_dialog, "actual authored dialogue after starting")
	need(game.save_data.get("mainprogress", "") == "010200", "first story reaches the correct progress gate")
	# Exercise player input directly through InputMap, not by editing positions mid-walk.
	var start := Vector2(816, 2304)
	need(game.load_map("bg_jjangpu", [816, 2304]), "ordinary field loads")
	game.session["field_boot_ready"] = 1
	game.save_data["mainprogress"] = "010200"
	var key := ""
	for sample: Array in [[Vector2.LEFT, "go_left"], [Vector2.RIGHT, "go_right"], [Vector2.UP, "go_up"], [Vector2.DOWN, "go_down"]]:
		if game._walkable(start + sample[0] * 8) and game._walkable(start + sample[0] * 2):
			key = sample[1]
			break
	need(not key.is_empty(), "a walkable test lane exists in the original mask")
	if not key.is_empty(): Input.action_press(key)
	await ticks(12)
	if not key.is_empty(): Input.action_release(key)
	need(game.player.position.distance_to(start) > 1.0, "input drives field movement")
	game.animation_step({"target": "player", "anim": "jump", "height": 32.0, "val": 0.48})
	await ticks(12)
	need(game.player.ground_jump > 1.0, "jump animates height while retaining ground depth")
	await ticks(30)
	need(is_zero_approx(game.player.ground_jump), "jump ends on the ground")
	need(not game._walkable(Vector2(-20, -20)), "bounds/mask prevent out-of-map movement")
	game.set_display_smooth(true)
	need(game.output.texture_filter == CanvasItem.TEXTURE_FILTER_LINEAR, "smooth display uses GPU texture filter")
	await capture("jjang-godot-field-smooth")
	game.set_display_smooth(false)
	need(game.output.texture_filter == CanvasItem.TEXTURE_FILTER_NEAREST, "pixel display uses nearest filter")
	check_zoom()
	need(game.save_data["event_followers"].is_empty(), "demo followers do not join the saved party")
	game.place({"target": "dani_k,rockie_k", "pos": [801, 2290]})
	game.follow({"follower": "dani_k,rockie_k", "leader": "player", "dist": 40.0}, true)
	need(game.save_data["event_followers"].size() == 2 and game.actor_list("dani_k")[0].following == game.player, "FOLLOW_START registers and binds party members")
	game.place({"target": "dani_k", "action": "remove"})
	need(game.actor_list("dani_k").is_empty() and game.save_data["event_followers"].size() == 2, "PLACE remove does not erase the party roster")
	game.follow({"follower": "rockie_k"}, false)
	need(game.save_data["event_followers"].size() == 1 and game.actor_list("rockie_k")[0].following == null, "FOLLOW_STOP removes only the named actor")
	# Use the real placed door; advance staged save to the condition that allows entry.
	game.save_data["progress_flower1_1"] = 1009
	game.session.erase("progress_flower1_1")
	game.player.position = Vector2(555, 1908)
	game.action()
	for i in 380:
		await physics_frame
		if game.vm.prompt == "talk": game.action()
		if not game.vm.active(): break
	need(game.map_id == "bg_jjangpu_inside", "authored conditional door enters the interior")
	var traveling: Array = game.actor_list("dani_k")
	need(traveling.size() == 1 and traveling[0].following == game.player, "remaining party member spawns once in the new map")
	game.player.position = Vector2(307, 423)
	game.action()
	await ticks(380)
	need(game.map_id == "bg_jjangpu", "authored return door goes back to the original map")
	need(game.write_save(), "save file is atomically written")
	var saved: Variant = JSON.parse_string(FileAccess.get_file_as_string(test_save))
	need(saved is Dictionary and saved.get("current_map") == "bg_jjangpu", "save round-trip preserves the map")
	need(game.vm.test_condition('mainprogress == "010200" and progress_flower1_1 in 1009,1010'), "editor condition dialect works")
	need(game.vm.start("ev_frog_minigame_trial"), "legacy seed-catching dialogue opens")
	var saw_retry := false
	for _i in 25:
		await physics_frame
		if game.vm.prompt == "talk":
			saw_retry = saw_retry or game.ui.copy.text.contains("다시 도전")
			game.vm.confirm()
		if not game.vm.active():
			break
	need(saw_retry and not game.vm.active() and game.save_data.get("progress_frog_minigame_tried") == 1
		and int(game.lookup("progress_frog_minigame_win", 0)) == 0, "disabled external game skips without awarding a win, matching Pygame")
	game.data.events["GLOBAL"]["__smoke_unsupported"] = {"steps": [
		{"type": "RESULT", "mainprogress": "broken"},
		{"type": "MAP", "target": "bg_pond00", "pos": [41, 63]},
		{"type": "MINIGAME_PLAY", "game": "__not_migrated"},
	]}
	need(game.vm.start("__smoke_unsupported"), "compatibility test event is runnable")
	await ticks(4)
	need(game.map_id == "bg_jjangpu" and game.save_data["mainprogress"] == "010200" and not game.vm.active(), "unsupported event rolls back map and progress")
	var rolled_back: Variant = JSON.parse_string(FileAccess.get_file_as_string(test_save))
	need(rolled_back is Dictionary and rolled_back.get("mainprogress") == "010200", "unsupported event also rolls back the disk save")
	game.data.events["GLOBAL"].erase("__smoke_unsupported")
	game.data.events["GLOBAL"]["__smoke_bookmark"] = {"steps": [
		{"type": "RESULT", "session": true, "test_session_only": 1, "test_bookmark": "temporary"},
		{"type": "RESULT", "test_bookmark": "committed", "+=test_counter": 2},
		{"type": "WAIT", "val": 45},
	]}
	need(game.vm.start("__smoke_bookmark"), "bookmark test starts")
	await ticks(4)
	need(game.vm.active() and game.lookup("test_bookmark") == "committed", "persistent result overrides temporary result while event waits")
	var bookmark: Variant = JSON.parse_string(FileAccess.get_file_as_string(test_save))
	need(bookmark is Dictionary and bookmark.get("test_bookmark") == "committed" and bookmark.get("test_counter") == 2 and not bookmark.has("test_session_only"), "mid-event bookmark keeps persistent values but not session flags")
	for id in game.data.maps:
		var spec: Dictionary = game.data.maps[id]
		need(game.data.texture("images/bg/" + str(spec.get("bg_img", ""))) != null, "background loads: " + id)
		need(game.data.mask("images/bg/" + str(spec.get("mask_img", ""))) != null, "mask loads: " + id)
	need(game.data.missing.is_empty(), "all assets used by this smoke route resolve")
	game.perf.begin()
	game.perf.start -= 2_000_000
	game.perf.last = Time.get_ticks_usec() - 17_000
	game.perf.last_tag = "smoke"
	game.perf.add_physics(3.0)
	game.perf.sample("smoke", false)
	var perf_path: String = game.perf.save()
	var numbers := FileAccess.get_file_as_string(perf_path)
	need("frame_ms: n=1" in numbers and "physics_ms: n=1 mean=3.00" in numbers, "performance log includes stage data")
	var missing_assets: Array = game.data.missing.keys()
	# Simulate closing during the wait, then start the same entry point from disk.
	game.queue_free()
	await process_frame
	game = GameScene.instantiate()
	root.add_child(game)
	await ticks(150)
	for _i in 1500:
		await physics_frame
		if game.vm.can_skip():
			game.action()
		if game.startup_phase == 2:
			break
	need(game.startup_phase == 2 and game.map_id == "bg_jjangpu", "reload resumes field without the first-run character picker")
	need(game.lookup("test_bookmark") == "committed" and game.lookup("test_session_only") == null, "restart reads only the committed bookmark")
	var restored: Array = game.actor_list("dani_k")
	need(game.save_data["event_followers"].size() == 1 and restored.size() == 1 and restored[0].following == game.player, "reload restores the field party without adding demo NPCs")
	game.follow({}, false)
	need(game.save_data["event_followers"].is_empty() and restored.size() == 1 and restored[0].following == null, "unqualified FOLLOW_STOP clears the party")
	print("JJANG_SMOKE assertions=", assertions, " failures=", failures, " missing_assets=", missing_assets)
	game.queue_free()
	await process_frame
	await process_frame
	quit(0 if failures.is_empty() else 1)

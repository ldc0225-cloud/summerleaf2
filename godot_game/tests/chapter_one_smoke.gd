extends SceneTree
## Play all shipped chapter-one events from a clean save. Teleport between
## authored interaction points only; the triggers still use normal field input.
const Game := preload("res://game.tscn")
const Arena := preload("res://runtime/bullfrog_arena.gd")
const Battle := preload("res://runtime/bullfrog_battle.gd")
const P := Battle.Phase
var game
var checks := 0
var failures: Array[String] = []
var opened := {}
var illustrations := {}
var illustrated_dialogue := false
var speech_art := false
var fairy_visible_during_dialogue := false
var flower_to_fairy_blended := false
var fairy_to_flower_blended := false
var captured_fairy := false
var captured_picture := false
var fading_in := false
var fading_out := false
var walked_together := false
var arrived_together := false
var child_runs_to_door := false
var parent_walks_out := false
var arrival_checked := false
var arrival_last_child := Vector2(560, 2352)
var arrival_max_step := 0.0
var dt := 1.0 / 60.0

func _initialize() -> void:
	call_deferred("run")

func need(ok: bool, label: String) -> bool:
	checks += 1
	if not ok:
		failures.append(label)
		push_error(label)
	return ok

func tick() -> void:
	var fade: Tween = game.ui.fade_tween
	if fade != null and fade.is_valid():
		fade.pause()
		fade.custom_step(dt)
	game._physics_process(dt)
	if game.vm.active() and game.vm.top_id == "ev_gl_post_demo_mainprogress_sample":
		_observe_arrival()
	for row: Dictionary in game.vm.stack:
		opened[row["id"]] = true
	for job: Dictionary in game.appearance_jobs:
		var alpha: float = job["actor"].modulate.a
		if alpha > 0.05 and alpha < 0.95:
			if job["remove"]:
				fading_out = true
			else:
				fading_in = true
	for morph: Dictionary in game.morph_jobs:
		var actor = morph["actor"]
		var old: Sprite2D = morph["ghost"]
		if actor.visible and actor.visual.texture != null and old.texture != null and actor.visual.texture != old.texture and absf(actor.visual.modulate.a - 0.5) < 0.05 and absf(old.modulate.a - 0.5) < 0.05:
			if actor.actor_id == "fairy1" and actor.position == Vector2(664, 2144):
				flower_to_fairy_blended = true
			elif actor.actor_id == "flower_fairy1_2" and flower_to_fairy_blended:
				fairy_to_flower_blended = true
	if game.vm.prompt == "talk" and "도와줘서 고마워!" in game.ui.copy.text:
		var fairies: Array = game.actor_list("fairy1")
		fairy_visible_during_dialogue = not fairies.is_empty() and fairies[0].visible and fairies[0].position == Vector2(664, 2144) and fairies[0].visual.texture != null and fairies[0].visual.modulate.a > 0.99 and is_equal_approx(fairies[0].event_zoom, 0.8)
	if game.ui.scene_picture.visible:
		illustrations[game.ui.scene_picture.texture] = true
		illustrated_dialogue = illustrated_dialogue or game.vm.prompt == "talk"
	if not game.ui.bubble_rows.is_empty():
		var sprite: Sprite2D = game.ui.bubble_rows[0]["sprite"]
		var bubble: Array = game.ui.bubble_rows[0]["frames"]
		speech_art = speech_art or (sprite.texture != null and bubble.has(sprite.texture))

func _observe_arrival() -> void:
	var family: Array = game.actor_list("player_parent")
	if family.is_empty():
		return
	var mom: Variant = family[0]
	var child: Variant = game.player
	if not arrival_checked:
		arrival_max_step = maxf(arrival_max_step, child.position.distance_to(arrival_last_child))
		arrival_last_child = child.position
		if not mom.path.is_empty() and not child.path.is_empty():
			walked_together = true
		if game.vm.prompt == "talk":
			arrival_checked = true
			arrived_together = mom.position.is_equal_approx(Vector2(560, 2112)) and child.position.is_equal_approx(Vector2(592, 2112)) and mom.path.is_empty() and child.path.is_empty()
	child_runs_to_door = child_runs_to_door or (child.anim_name == "run" and child.position.y < 2112 and child.position.y > 1922)
	parent_walks_out = parent_walks_out or (not child.visible and mom.anim_name == "walk" and mom.position.y > 2120 and mom.position.y < 2352)

func settle() -> bool:
	for _i in 12000:
		if game.vm.prompt in ["choice", "talk"]:
			game.ui.yes.pressed.emit()
		tick()
		var fairy_shot := OS.get_environment("JJANG_FAIRY_SCREENSHOT")
		if not captured_fairy and not fairy_shot.is_empty() and fairy_visible_during_dialogue:
			captured_fairy = true
			await process_frame
			await RenderingServer.frame_post_draw
			var fairy_screen := root.get_texture().get_image()
			need(fairy_screen != null and fairy_screen.get_size() == Vector2i(640, 480) and fairy_screen.save_png(fairy_shot) == OK, "fairy reveal at actual viewport resolution")
			var fairy = game.actor_list("fairy1")[0]
			var foot := Vector2i(game._world_to_hud(fairy.position) * 2.0)
			fairy.visual.hide()
			await process_frame
			await RenderingServer.frame_post_draw
			var without_fairy := root.get_texture().get_image()
			var changed := 0
			for y in range(maxi(0, foot.y - 75), mini(480, foot.y)):
				for x in range(maxi(0, foot.x - 30), mini(640, foot.x + 30)):
					if fairy_screen.get_pixel(x, y) != without_fairy.get_pixel(x, y):
						changed += 1
			fairy.visual.show()
			need(changed >= 20, "the first fairy speech has visible fairy pixels on the field")
		var screenshot := OS.get_environment("JJANG_CHAPTER_SCREENSHOT")
		if not captured_picture and not screenshot.is_empty() and game.ui.scene_picture.visible and game.vm.prompt == "talk":
			captured_picture = true
			for _frame in 50:
				await process_frame
			await RenderingServer.frame_post_draw
			var image := root.get_texture().get_image()
			need(image is Image and image.save_png(screenshot) == OK, "illustrated dialogue renders at actual viewport size")
		if not game.vm.active():
			return true
	return need(false, "event never finished: " + game.vm.top_id)

func visit(pos: Vector2, id: String, tap: bool) -> bool:
	game.player.position = pos
	game.player.previous = pos
	game.player.clear_motion()
	game._clear_walk_route()
	game.camera_damping = 0.0
	game._update_camera(dt)
	game._sync_field_hints()
	if tap:
		var point: Vector2 = game._world_to_hud(pos)
		for hint: Dictionary in game.ui.field_hints:
			if hint["event"] == id:
				point = hint["at"]
				break
		var input := InputEventMouseButton.new()
		input.position = point
		input.button_index = MOUSE_BUTTON_LEFT
		input.pressed = true
		game._unhandled_input(input)
	else:
		tick()
	return need(game.vm.active() and game.vm.top_id == id, "original field interaction starts " + id) and await settle()

func kids_on_map() -> Array:
	return game.field_npcs.filter(func(a): return a.actor_id in game.KIDS)

func talk_to(key: String, expected: String) -> bool:
	var actors: Array = game.actor_list(key)
	if not need(actors.size() == 1, "one talkable actor: " + key):
		return false
	var actor = actors[0]
	var at: Vector2 = actor.position + Vector2(0, 26)
	need(game._interaction_event(game._interaction_spec(actor)) == expected, "correct authored binding for " + key)
	return await visit(at, expected, true)

func route(from: Vector2i, destinations: Array, arena: Arena) -> Vector2i:
	if from in destinations:
		return Arena.INVALID_TILE
	var queue: Array[Vector2i] = [from]
	var first := {from: Arena.INVALID_TILE}
	while not queue.is_empty():
		var at: Vector2i = queue.pop_front()
		for d: Vector2i in Arena.CARDINAL:
			var next := at + d
			if first.has(next) or not arena.can_jump(at, next):
				continue
			first[next] = next if at == from else first[at]
			if next in destinations:
				return first[next]
			queue.append(next)
	return Arena.INVALID_TILE

func win_battle() -> bool:
	if not need(is_instance_valid(game.bullfrog), "story opens playable boss battle"):
		return false
	var b: Battle = game.bullfrog.battle
	b.rng.seed = 9417
	for _i in 30500:
		if b.moving_allowed():
			var targets: Array = []
			if b.phase == P.WAVES and b.settled < b.waves.size():
				targets = b.waves[b.settled].safe
			elif b.phase in [P.ALLY_READY, P.COUNTER] and b.ally != Arena.INVALID_TILE:
				targets = [b.ally]
			if not targets.is_empty():
				var next := route(b.tile, targets, b.arena)
				if next != Arena.INVALID_TILE:
					game.bullfrog.jump_to(next)
		tick()
		if game.vm.top_id == "ev_bullfrog_exit" and game.vm.active():
			return await settle()
	return need(false, "chapter boss could not be won")

func run() -> void:
	var save := OS.get_environment("JJANG_GODOT_TEST_SAVE")
	if not save.get_file().begins_with("jjang-smoke-") or FileAccess.file_exists(save):
		quit(3)
		return
	game = Game.instantiate()
	root.add_child(game)
	game.set_physics_process(false)
	game.vm.abort()
	game.vm.abort() # Abort of the intro starts the demo; skip both for this chapter test.
	game.ui._select("summer_k")
	for _frame in 48:
		await physics_frame
		if game.startup_phase == 2:
			break
	for _i in 30:
		tick()
		if game.vm.active():
			await settle()
		if game.lookup("mainprogress") == "010200":
			break
	need(game.lookup("mainprogress") == "010200", "new story plays actual first meeting")
	need(walked_together and arrived_together and arrival_max_step < 2.0,
		"both characters walk in parallel with no teleport, then reach their original marks before dialogue")
	need(child_runs_to_door and parent_walks_out, "child uses authored run to the door, mother still walks away")
	var flowers: Array = game.actor_list("flower1_")
	if need(not flowers.is_empty(), "first meeting authored flower exists"):
		var foot: Vector2 = flowers[0].position
		await visit(foot - Vector2(6, 0), "ev_flower1_1", true)
	need(game.lookup("progress_flower1_1") == 1002 and is_instance_valid(game.carried), "picked flower sets temporary progress")
	await visit(Vector2(659, 2142), "ev_flower1_talk", true)
	need(game.lookup("progress_flower1_1") == 1003, "planting commits progress")
	await visit(Vector2(659, 2142), "ev_flower1_talk", true)
	need(game.lookup("progress_flower1_1") == 1003, "dry flower cannot advance without water")
	await visit(Vector2(752, 1936), "ev_wateringcan", true)
	need(game.lookup("progress_wateringcan") == 1002 and is_instance_valid(game.carried) and game.carried.actor_id == "wateringcan2", "clean save can pick up a full watering can")
	await visit(Vector2(659, 2142), "ev_flower1_talk", true)
	need(game.lookup("progress_flower1_1") == 1004 and not is_instance_valid(game.carried) and not game.actor_list("wateringcan2").is_empty(), "watering changes plant and returns a refilled can")
	need(game.actor_list("flower_fairy1_1").is_empty() and not game.actor_list("flower_fairy1_2").is_empty(), "watering swaps to the authored revived sprite")
	game.load_map(game.map_id, game.player.position)
	need(not game.actor_list("flower_fairy1_2").is_empty(), "revived plant remains after map reload")
	await visit(Vector2(659, 2142), "ev_flower1_talk", true)
	need(game.lookup("progress_flower1_1") == 1005 and opened.get("ev_flower1_4_1", false), "first fairy dialogue plays the illustrated story")
	need(flower_to_fairy_blended and fairy_visible_during_dialogue, "original touch crossfades to a visible fairy at the flower's feet before the first line")
	need(fairy_to_flower_blended and game.actor_list("fairy1").is_empty(), "the same actor crossfades back to a fully visible flower")
	need(illustrations.size() == 9 and illustrated_dialogue and not game.ui.scene_picture.visible, "all nine illustrations stay behind narrations and hide on removal")
	need(speech_art, "character dialogue uses authored animated speech bubbles")
	var revived: Array = game.actor_list("flower_fairy1_2")
	if need(not revived.is_empty() and revived[0].tint_material != null, "revived flower restores its persistent pulse"):
		var strength: float = revived[0].tint_material.get_shader_parameter("strength")
		revived[0]._tick_entity_tint(0.25)
		need(not is_equal_approx(strength, revived[0].tint_material.get_shader_parameter("strength")), "pulse strength follows original timeline")
	var before_snack: Dictionary = game.save_data.duplicate(true)
	await visit(Vector2(559, 1912), "ev_jjangpu_inside", true)
	need(game.map_id == "bg_jjangpu_inside" and game.lookup("progress_snack") == 1 and game.lookup("progress_flower1_1") == 1005,
		"first visit opens free snack interactions without unlocking the pond")
	var guests := kids_on_map()
	need(guests.size() == 5 and guests.all(func(a): return a.actor_id != "summer_k" and a.anim_name == "seat_idle" and a.visual.texture != null), "all five friends sit using authored art, with no duplicate player")
	var snack_shot := OS.get_environment("JJANG_SNACK_SCREENSHOT")
	if not snack_shot.is_empty():
		await process_frame
		await RenderingServer.frame_post_draw
		var frame := root.get_texture().get_image()
		need(frame.get_size() == Vector2i(640, 480) and frame.save_png(snack_shot) == OK, "actual snack scene in 640×480")
	await talk_to("ppiyak_a", "ev_snack_teacher_wait")
	need(game.map_id == "bg_jjangpu_inside", "teacher waits until children have spoken")
	for actor in guests:
		var id: String = actor.actor_id
		await talk_to(id, "ev_snack_" + id)
		if actor == guests[0]:
			await talk_to(id, "ev_snack_" + id)
			need(game.lookup("progress_snack_count", 0) == 1, "repeating one friend does not count twice")
	need(game.lookup("progress_snack_count", 0) == 5, "five distinct conversations counted")
	var progress_disk: Variant = JSON.parse_string(FileAccess.get_file_as_string(save))
	need(progress_disk is Dictionary and progress_disk.get("progress_snack_count", 0) == 5 and progress_disk.get("current_map") == "bg_jjangpu_inside", "snack conversations survive resuming")
	await talk_to("ppiyak_a", "ev_flower1_5_2a")
	need(game.map_id == "bg_jjangpu" and game.lookup("progress_snack") == 2 and game.lookup("progress_flower1_1") == 1005,
		"teacher fades outside before the clue unlocks pond")
	need(kids_on_map().size() == 3 and game._followers().is_empty(), "three outside friends wander, none follow")
	need(kids_on_map().all(func(a): return a.roam_mode == "wander" and a.following == null), "outside children roam")
	await talk_to("rockie_k", "ev_rockie_pond_clue")
	need(opened.get("ev_flower1_5_2", false) and game.lookup("progress_pond_clue") == 1 and game.lookup("progress_flower1_1") == 1005,
		"Rockie's replayable flashback grants a clue, not pond entry until fairy learns it")
	await talk_to("rockie_k", "ev_daycare_rockie_k")
	await visit(Vector2(659,2142), "ev_flower1_talk", true)
	need(game.lookup("progress_flower1_1") == 1006 and game._followers().is_empty(), "private fairy talk opens pond with no child party")
	await visit(Vector2(1350, 2504), "ev_gotothepond00", false)
	need(game.map_id == "bg_pond02" and opened.get("ev_flower1_5_4", false), "pond contact plays the journey and sets up the boss")
	await visit(Vector2(744, 412), "ev_flower1_5_5_1", false)
	if await win_battle():
		need(game.lookup("progress_flower1_1") == 1007 and game.map_id == "bg_pond00", "winning the boss brings the windflower seed back to the near bank")
		await visit(Vector2(8, 62), "ev_gotothejjangpu3", false)
		var bookmark: Variant = JSON.parse_string(FileAccess.get_file_as_string(save))
		need(game.map_id == "bg_jjangpu" and opened.get("ev_flower1_5_6", false) and game.lookup("progress_flower1_1") == 1008, "the real chapter outro plays and completes")
		need(bookmark is Dictionary and int(bookmark.get("progress_flower1_1", 0)) == 1008, "the completed chapter is written to disk")
	need(game.vm.unsupported.is_empty(), "chapter encounters no unsupported event commands")
	need(fading_in and fading_out and game.appearance_jobs.is_empty(), "story PLACE fades in and out, without leaving transition jobs")
	var villagers: Array = game.actor_list("nachos_a")
	if need(not villagers.is_empty() and villagers[0].roam_mode == "wander", "original market NPC loads authored randomwalk"):
		var npc: Variant = villagers[0]
		game.camera_pos = npc.position
		var initial: Vector2 = npc.position
		seed(39027)
		for _i in 8:
			game._tick_ambient_npc(npc, 3.0)
			if not npc.path.is_empty():
				break
		need(not npc.path.is_empty() and npc.path[0].distance_to(npc.origin) <= 64.0 and game._walkable(npc.path[0]), "ambient NPC chooses a reachable point inside its radius")
		npc.update_actor(0.08)
		need(npc.position.distance_to(initial) > 0.0, "ambient NPC really walks")
	var finished_bookmark: Dictionary = game.saved_disk.duplicate(true)
	# Check the roster for every selection after snacks, including replacement
	# indoors when one of the two frequently seated children is the protagonist.
	for id: String in game.KIDS:
		game.save_data["player_char"] = id
		game.player.change_skin(id)
		game.save_data["progress_snack"] = 2
		need(game.load_map("bg_jjangpu_inside", Vector2(331,407)), "load indoor free roam")
		var inner: Array = kids_on_map().map(func(a): return a.actor_id)
		need(game.load_map("bg_jjangpu", Vector2(563,1950)), "load outdoor free roam")
		var outer: Array = kids_on_map().map(func(a): return a.actor_id)
		var all := inner + outer
		need(inner.size() == 2 and outer.size() == 3 and all.size() == 5 and not id in all and all.all(func(k): return all.count(k) == 1),
			"%s has 5 unique other kids split 2 indoor, 3 outdoor" % id)

	game.save_data = before_snack
	game.session.clear()
	game.save_data["player_char"] = "rockie_k"
	game.save_data["parent_char"] = "sugar_a"
	game.player.change_skin("rockie_k")
	game.save_data["progress_snack"] = 2
	game.load_map("bg_jjangpu", Vector2(659,2142))
	var rockies: Array = game.actor_list("rockie_k")
	need(rockies.size() == 1 and rockies[0] == game.player, "Rockie protagonist has no NPC duplicate")
	await visit(Vector2(659,2142), "ev_flower1_talk", true)
	need(game.lookup("progress_flower1_1") == 1006 and game.lookup("progress_pond_clue") == 1, "Rockie remembers the glowing eggs himself and unlocks pond")
	game.saved_disk = {"current_map":"bg_jjangpu", "progress_flower1_1":1006}
	game.save_data.erase("progress_snack")
	game.save_data["block02"] = 1
	game.save_data["event_followers"] = [{"follower":"summer_k", "leader":"player"}]
	game.save_data["placed_by_map"] = {"bg_jjangpu":{"summer_k":{"id":"summer_k", "prop":false, "pos":[570,2000]}}}
	game._migrate_private_fairy_save()
	game.load_map("bg_jjangpu", Vector2(563,1950))
	need(game.lookup("progress_snack") == 2 and game.lookup("progress_flower1_1") == 1006 and game.lookup("block02") == 0,
		"old 1006 save keeps its pond unlock and free roam")
	need(game._followers().is_empty() and kids_on_map().size() == 3, "old saved party and placed clones do not return")
	need(game._write_save_data(finished_bookmark), "restore completed save after separate branch fixtures")
	game.music_stop({"fade_out": 0.0})
	game.music.stream = null
	await create_timer(0.2).timeout
	game.queue_free()
	await process_frame
	# A fresh scene must load the completed bookmark, not re-enter chapter one.
	game = Game.instantiate()
	root.add_child(game)
	game.set_physics_process(false)
	need(game.saved_disk.get("progress_flower1_1", 0) == 1008 and game.saved_disk.get("current_map") == "bg_jjangpu",
		"fresh runtime loads the finished chapter bookmark")
	game.queue_free()
	await process_frame
	print("CHAPTER_ONE checks=", checks, " failures=", failures, " events=", opened)
	quit(0 if failures.is_empty() else 1)

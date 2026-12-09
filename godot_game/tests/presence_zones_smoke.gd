extends SceneTree
const Game := preload("res://game.tscn")
var game
var checks := 0
var failures: Array[String] = []

func _initialize() -> void:
	call_deferred("run")

func need(ok: bool, item: String) -> void:
	checks += 1
	if not ok:
		failures.append(item)
		push_error(item)

func stand(at: Vector2, frames := 22) -> void:
	game.player.position = at
	game.player.previous = at
	for _i in frames:
		game._physics_process(1.0 / 60.0)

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
	need(game.load_map("bg_jjangpu", Vector2(526, 1960)), "loads original school map")
	var walls: Array = game.actor_list("jjangpu2_house,jjangpu2_houseroof,jjangpu2_house2")
	var ordinary_shear: float = game.shear_goal
	need(game.field_presence.zones.size() == 2 and walls.size() == 3 and ordinary_shear > 0.0, "loads the original stair zones and props without new map data")
	stand(Vector2(526, 1925))
	need(game.field_presence.active == 0 and game.player.z_index == 2 and absf(game.shear) < 0.01,
		"lower stairs bring the player above the scenery and remove shear")
	stand(Vector2(526, 1876), 1)
	need(game.field_presence.active == 0, "overlap keeps the already-selected zone")
	stand(Vector2(526, 1852))
	need(game.field_presence.active == 1 and game.player.z_index == 0 and absf(game.shear) < 0.01, "upper stairs restore ordinary player layer")
	for actor in walls:
		need(actor.z_index == -1, "upper stairs put %s behind the player" % actor.actor_id)
	stand(Vector2(538, 1970))
	for actor in walls:
		need(actor.z_index == 0, "outside the stairs restores authored layer for %s" % actor.actor_id)
	need(game.field_presence.active == -1 and is_equal_approx(game.shear, ordinary_shear), "leaving restores the ordinary field shear")
	stand(Vector2(526, 1925))
	need(game.vm.start("ev_attention01") and game.player.z_index == 0 and game.field_presence.active == -1,
		"authored event startup removes temporary layers before executing steps")
	game.vm.update(1.0 / 60.0)
	stand(Vector2(526, 1925))
	need(game.player.z_index == 2, "returning to free play reapplies the location's layer")
	need(game.load_map("bg_jjangpu_inside", Vector2(127, 194)) and game.field_presence.zones.is_empty() and game.player.z_index == 0,
		"new map never inherits old stair state")
	print("PRESENCE_ZONES checks=", checks, " failures=", failures)
	game.music_stop({"fade_out":0.0})
	game.music.stream = null
	await create_timer(0.2).timeout
	game.queue_free()
	await process_frame
	quit(0 if failures.is_empty() else 1)

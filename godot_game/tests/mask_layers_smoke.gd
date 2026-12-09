extends SceneTree

const Game := preload("res://game.tscn")
const Legacy := preload("res://runtime/legacy_data.gd")
const WHITE_FOOT := Vector2(965, 84)
const GREEN_FOOT := Vector2(978, 84)
const DITCH_FOOT := Vector2(1200, 200)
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

func tick(n := 1) -> void:
	for _i in n:
		game._physics_process(1.0 / 60.0)

func tap(at: Vector2) -> void:
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.position = game._world_to_hud(at)
	game._unhandled_input(press)

func run() -> void:
	var save := OS.get_environment("JJANG_GODOT_TEST_SAVE")
	if not save.get_file().begins_with("jjang-smoke-"):
		quit(3)
		return
	var colors := Image.create(7, 1, false, Image.FORMAT_RGB8)
	var swatches := [Color(0.8,0.8,0.8), Color.RED, Color.GREEN, Color(0.5,0.5,1), Color.BLUE, Color.BLACK, Color(1,1,0)]
	var expected := [0, 1, 2, 3, Legacy.MASK_DITCH, Legacy.MASK_WALL, Legacy.MASK_WALL]
	for i in swatches.size():
		colors.set_pixel(i, 0, swatches[i])
		need(Legacy.terrain_layer(colors, Vector2(i, 0)) == expected[i], "authored mask color %d keeps source classification" % i)
	need(Legacy.terrain_layer(colors, Vector2(7, 0)) == Legacy.MASK_OUTSIDE, "mask image bounds stay blocked")
	game = Game.instantiate()
	root.add_child(game)
	game.set_physics_process(false)
	game.startup_phase = 2
	game.vm.abort()
	game.session["gamestart"] = 2
	game.session["field_boot_ready"] = 1
	game.save_data["mainprogress"] = "010200"
	need(game.load_map("bg_baseball1", WHITE_FOOT), "load original stadium")
	need(Legacy.terrain_layer(game.walk_mask, WHITE_FOOT) == 0 and Legacy.terrain_layer(game.walk_mask, GREEN_FOOT) == 2,
		"reads adjacent source white and yellow-green field cells")
	need(Legacy.terrain(game.walk_mask, DITCH_FOOT) == "ditch" and not game._walkable(DITCH_FOOT, false),
		"original blue stadium barrier remains non-walkable")
	need(game.player.z_index == 0, "white starting position has ground render order")

	# Keep the actual stadium image and bind one controlled prop to the
	# boundary, to isolate the collision rules from activity state.
	game._map_entity({"name": "tree1", "instance_id": "__layer_probe",
		"pos": [GREEN_FOOT.x, GREEN_FOOT.y], "collision": true, "layer": 2}, true)
	var blocker: Variant = game.actors_by_key["__layer_probe"]
	need(blocker.position == GREEN_FOOT and game.blockers.has(blocker), "uses an actual solid prop in the collision fixture")
	need(not game._walkable(GREEN_FOOT) and game.player.z_index == 0,
		"the destination layer blocks the player before entering it")
	blocker.z_index = 0
	need(game._walkable(GREEN_FOOT), "a white-layer prop cannot block the same green destination")
	game._remove_actor(blocker)
	game.player.height_offset = 12.0
	tap(GREEN_FOOT)
	tick(40)
	need(game.player.position.distance_to(GREEN_FOOT) < 1.0 and game.player.z_index == 2,
		"one tap walks across the actual stadium color boundary and updates draw layer")
	need(is_equal_approx(game.player.height_offset, 12.0), "mask layer does not lift the sprite")
	tap(WHITE_FOOT)
	tick(40)
	need(game.player.position.distance_to(WHITE_FOOT) < 1.0 and game.player.z_index == 0,
		"walking back restores the white layer")

	game.field_presence.load_zones([{"rect": [955, 74, 33, 24], "player": {"layer": 5}}])
	tick()
	need(game.player.z_index == 5, "a location can override the player's displayed layer")
	tap(GREEN_FOOT)
	tick(40)
	need(game.player.z_index == 5 and game.player.position.distance_to(GREEN_FOOT) < 1.0,
		"ground movement updates under the location override without flicker")
	need(game.vm.start("ev_char_nachos_a") and game.player.z_index == 2,
		"starting a cutscene removes the override and restores the current ground, not its old white value")
	game.tune({"target": "player", "layer": 7})
	tick()
	need(game.player.z_index == 7, "the cutscene's explicit layer is respected")
	game.vm.abort()

	need(game.load_map("bg_pond01", Vector2(160, 120)) and game.player.z_index == 2,
		"spawning/resuming on a real green pond cell initializes the player layer")
	Input.action_press("go_right")
	tick(12)
	Input.action_release("go_right")
	need(game.player.position.x > 165.0 and game.player.z_index == 2,
		"ordinary directional input also follows the mask layer")
	need(game.load_map("bg_jjangpu", Vector2(526, 1960)) and game.player.z_index == 0,
		"a different map starts from its own mask rather than inheriting old layer")
	need(is_zero_approx(game.player.ground_jump), "no new automatic or directly triggered jump control")
	print("MASK_LAYERS checks=", checks, " failures=", failures)
	quit(0 if failures.is_empty() else 1)

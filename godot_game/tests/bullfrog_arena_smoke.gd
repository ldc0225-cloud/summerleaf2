extends SceneTree

const Data := preload("res://runtime/legacy_data.gd")
const Arena := preload("res://runtime/bullfrog_arena.gd")
var checks := 0
var failures := 0

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, title: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(title)

func run() -> void:
	var data := Data.new()
	check(data.boot(OS.get_cmdline_user_args().has("--source-tree")), "original datasets load")
	var arena := Arena.new()
	check(arena.configure(data, "bg_pond01"), "original pond map config combines with shipped defaults")
	if arena.leaves.is_empty():
		quit(1)
		return
	check(arena.config["combat_enabled"] and arena.config["sets_to_win"] == 3 and arena.config["dodges_before_counter"] == 3, "original three sets of three dodges")
	check(arena.leaves.size() == 44 and arena.boss.size == Vector2i(4, 3), "44 lotus platforms around a 12-tile boss")
	check(arena.start == Vector2i(0, 6) and arena.center(arena.start) == Vector2(48, 464), "start matches the pond's authored coordinates")
	check(arena.tile_at(Vector2(31.9, 464)) == Arena.INVALID_TILE and arena.tile_at(Vector2(288, 464)) == Arena.INVALID_TILE, "side bounds are exclusive")
	check(arena.tile_at(arena.center(Vector2i(2, 2))) == Arena.INVALID_TILE, "pointer cannot target the boss floor space")
	check(arena.tile_at(arena.center(arena.start)) == arena.start, "pointer center resolves to its visual tile")
	check(arena.can_jump(arena.start, arena.start + Vector2i.RIGHT), "horizontal jump")
	check(arena.can_jump(arena.start, arena.start + Vector2i.UP), "vertical jump")
	check(not arena.can_jump(arena.start, arena.start + Vector2i(1, -1)), "cannot jump diagonally")
	check(not arena.can_jump(Vector2i(1, 2), Vector2i(2, 2)), "cannot jump on the boss")
	check(arena.camera_center == Vector2(160, 360) and arena.intro_center == Vector2(160, 60), "authored intro and fixed arena framing")
	check(arena.exit_map == "bg_jjangpu" and arena.exit_pos == Vector2(816, 2304) and arena.win_flag == "progress_bullfrog_win", "authored return destination and story flag")
	var right := arena.start + Vector2i.RIGHT
	check(arena.occupancy(arena.start, right, 0.399) == arena.start, "jump is not invincible; hit origin before landing")
	check(arena.occupancy(arena.start, right, 0.4) == right, "hit destination on landing")
	var rng := RandomNumberGenerator.new()
	rng.seed = 17
	for set_index in 3:
		var plan := arena.waves(set_index, rng)
		check(plan.size() == 3, "each normal turn has three waves")
		for wave_ix in plan.size():
			var wave := plan[wave_ix]
			var shadow_time: float = [2.5, 2.0, 1.7][set_index]
			var safe_count: int = [16, 14, 12][set_index]
			check(wave.safe.size() == safe_count and wave.danger.size() == 44 - safe_count, "original safe counts and full coverage")
			var unique := {}
			for tile in wave.safe + wave.danger:
				unique[tile] = true
			check(unique.size() == 44, "safe and danger form a unique tile partition")
			check(is_equal_approx(wave.shadow_at, float(wave_ix) * 2.0) and is_equal_approx(wave.drop_at - wave.shadow_at, shadow_time), "original shadow starts and window")
			check(is_equal_approx(wave.impact_at - wave.drop_at, 0.5) and is_equal_approx(wave.end_at - wave.impact_at, 1.0), "original fall and impact timing")
		if set_index == 0:
			check(plan[1].shadow_at < plan[0].drop_at, "first two warnings can overlap")
	var penalty := arena.waves(0, rng, true)
	check(penalty.size() == 1 and penalty[0].safe.is_empty() and penalty[0].danger.size() == 44 and is_equal_approx(penalty[0].drop_at, 0.5), "counter miss warns briefly then strikes every leaf")
	check(data.bullfrog_defaults["grid_origin_y"] == 16.0, "map overrides don't mutate shared defaults")
	if OS.has_environment("JJANG_GODOT_REQUIRE_PACK"):
		check(data.root == "res://content", "reads packaged defaults and map")
	print("BULLFROG_ARENA checks=%d failures=%d" % [checks, failures])
	quit(1 if failures > 0 else 0)

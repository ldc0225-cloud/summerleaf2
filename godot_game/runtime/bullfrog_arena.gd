extends RefCounted
## Arena geometry and drop schedules shared by the intro, traversal and battle.
## The defaults match activities/bullfrog.py; the authored map may override them.
const INVALID_TILE := Vector2i(-1, -1)
const CARDINAL := [Vector2i.RIGHT, Vector2i.LEFT, Vector2i.DOWN, Vector2i.UP]

var config: Dictionary
var tile_size: int
var origin: Vector2
var grid: Rect2i
var boss: Rect2i
var leaves: Array[Vector2i] = []
var start: Vector2i = INVALID_TILE
var camera_center: Vector2
var intro_center: Vector2
var exit_map: String
var exit_pos: Vector2
var win_flag: String

func configure(data, map_id: String) -> bool:
	var spec: Dictionary = data.maps.get(map_id, {})
	config = data.bullfrog_defaults.duplicate(true)
	leaves.clear()
	start = INVALID_TILE
	if spec.is_empty() or config.is_empty():
		return false
	var overrides: Variant = spec.get("bullfrog", {})
	if overrides is Dictionary:
		config.merge(overrides.duplicate(true), true)
	tile_size = int(config["tile_size"])
	grid = Rect2i(0, 0, int(config["grid_cols"]), int(config["grid_rows"]))
	if tile_size <= 0 or not grid.has_area():
		return false
	origin = Vector2(config["grid_origin_x"], config["grid_origin_y"])
	boss = Rect2i(int(config["boss_col"]), int(config["boss_row"]), int(config["boss_w"]), int(config["boss_h"]))
	for row in grid.size.y:
		for col in grid.size.x:
			var tile := Vector2i(col, row)
			if not boss.has_point(tile):
				leaves.append(tile)
	if leaves.is_empty():
		return false
	var configured_start := Vector2i(config["start_col"], config["start_row"])
	start = configured_start if is_leaf(configured_start) else leaves[0]
	camera_center = _point(config.get("cam_fixed"), Vector2(160, 120))
	intro_center = _point(config.get("intro_cam_from"), Vector2(camera_center.x, float(config["intro_cam_from_y"])))
	var original_exit := str(data.bullfrog_defaults["exit_map"])
	exit_map = str(config.get("exit_map", "")).strip_edges()
	if exit_map.is_empty():
		exit_map = original_exit
	exit_pos = _point(config.get("exit_pos"), _point(data.bullfrog_defaults["exit_pos"], Vector2.ZERO))
	win_flag = str(config.get("story_win_flag", "")).strip_edges()
	if win_flag.is_empty():
		win_flag = str(data.bullfrog_defaults["story_win_flag"])
	return true

func _point(raw: Variant, fallback: Vector2) -> Vector2:
	if raw is Array and raw.size() >= 2 and (raw[0] is float or raw[0] is int) and (raw[1] is float or raw[1] is int):
		return Vector2(raw[0], raw[1])
	return fallback

func is_leaf(tile: Vector2i) -> bool:
	return grid.has_point(tile) and not boss.has_point(tile)

func center(tile: Vector2i) -> Vector2:
	return origin + (Vector2(tile) + Vector2(0.5, 0.5)) * tile_size

func tile_at(point: Vector2) -> Vector2i:
	var local := (point - origin) / tile_size
	var tile := Vector2i(floori(local.x), floori(local.y))
	return tile if is_leaf(tile) else INVALID_TILE

func can_jump(from: Vector2i, to: Vector2i) -> bool:
	return is_leaf(from) and is_leaf(to) and (to - from) in CARDINAL

func occupancy(from: Vector2i, to: Vector2i, jump_elapsed: float) -> Vector2i:
	var origin_fraction := clampf(float(config["jump_hit_origin_frac"]), 0.0, 1.0)
	var duration := float(config["player_jump_sec"])
	return from if jump_elapsed < maxf(duration, 0.0) * origin_fraction else to

func spread_tiles(count: int, rng: RandomNumberGenerator) -> Array[Vector2i]:
	var available: Array[Vector2i] = leaves.duplicate()
	var result: Array[Vector2i] = []
	if count <= 0 or available.is_empty():
		return result
	if count >= available.size():
		return available
	for i in range(available.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var value: Vector2i = available[i]
		available[i] = available[j]
		available[j] = value
	result.append(available.pop_front())
	while result.size() < count:
		var best_index := 0
		var best_distance := -1
		for i in available.size():
			var distance := grid.size.x + grid.size.y
			for picked in result:
				var delta: Vector2i = available[i] - picked
				distance = mini(distance, absi(delta.x) + absi(delta.y))
			if distance > best_distance or (distance == best_distance and rng.randf() < 0.5):
				best_index = i
				best_distance = distance
		result.append(available.pop_at(best_index))
	return result

func waves(set_index: int, rng: RandomNumberGenerator, penalty := false) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var safe_counts: Array = config["safe_tiles_by_set"]
	var shadow_times: Array = config["shadow_sec_by_set"]
	if safe_counts.is_empty() or shadow_times.is_empty() or leaves.is_empty():
		return result
	var safe_count := clampi(int(safe_counts[clampi(set_index, 0, safe_counts.size() - 1)]), 1, maxi(1, leaves.size() - 1))
	var shadow_sec := maxf(0.25, float(shadow_times[clampi(set_index, 0, shadow_times.size() - 1)]))
	var count := maxi(1, int(config["drop_wave_count"]))
	var gap := maxf(0.05, float(config["drop_wave_gap_sec"]))
	if penalty:
		count = 1
		shadow_sec = maxf(0.05, float(config["counter_miss_shadow_sec"]))
	for i in count:
		var safe: Array[Vector2i] = []
		if not penalty and leaves.size() > 1:
			safe = spread_tiles(safe_count, rng)
		var danger: Array[Vector2i] = []
		for tile in leaves:
			if tile not in safe:
				danger.append(tile)
		var start_at := i * gap
		var drop_at := start_at + shadow_sec
		var impact_at := drop_at + maxf(0.0, float(config["drop_fall_sec"]))
		result.append({"safe": safe, "danger": danger, "shadow_at": start_at, "drop_at": drop_at,
			"impact_at": impact_at, "end_at": impact_at + maxf(0.0, float(config["drop_impact_sec"]))})
	return result
